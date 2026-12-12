import hashlib
import json

from sqlalchemy.exc import IntegrityError
from starlette.types import ASGIApp, Message, Receive, Scope, Send

from app.core.database import SessionLocal
from app.models.idempotency_record import IdempotencyRecord


class IdempotencyMiddleware:
    def __init__(self, app: ASGIApp):
        self.app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http" or scope.get("method") not in {"POST", "PUT", "PATCH", "DELETE"}:
            await self.app(scope, receive, send)
            return
        headers = {key.lower(): value for key, value in scope.get("headers", [])}
        key = headers.get(b"x-idempotency-key", b"").decode("ascii", "ignore")
        if not key or len(key) > 128:
            await self.app(scope, receive, send)
            return
        # The same client key must not replay one workspace's response to another.
        authorization = headers.get(b"authorization", b"")
        key = hashlib.sha256(authorization + b":" + key.encode()).hexdigest()

        chunks = []
        more = True
        while more:
            message = await receive()
            if message["type"] != "http.request":
                continue
            chunks.append(message.get("body", b""))
            more = message.get("more_body", False)
        body = b"".join(chunks)
        fingerprint = hashlib.sha256(
            scope["method"].encode()
            + b"\n"
            + scope.get("path", "").encode()
            + b"?"
            + scope.get("query_string", b"")
            + b"\n"
            + body
        ).hexdigest()
        db = SessionLocal()
        try:
            record = db.get(IdempotencyRecord, key)
            if record is not None:
                if record.fingerprint != fingerprint:
                    await self._respond(send, 409, b'{"detail":"This request key was already used for different data."}')
                    return
                if record.response_status is None or record.response_body is None:
                    await self._respond(send, 409, b'{"detail":"This request is still being processed."}')
                    return
                await self._respond(send, record.response_status, record.response_body.encode())
                return
            db.add(IdempotencyRecord(key=key, fingerprint=fingerprint))
            try:
                db.commit()
            except IntegrityError:
                db.rollback()
                record = db.get(IdempotencyRecord, key)
                if record is not None and record.fingerprint == fingerprint and record.response_body is not None:
                    await self._respond(send, record.response_status or 200, record.response_body.encode())
                else:
                    await self._respond(send, 409, b'{"detail":"This request is already being processed."}')
                return

            sent = False

            async def replay_receive() -> Message:
                nonlocal sent
                if not sent:
                    sent = True
                    return {"type": "http.request", "body": body, "more_body": False}
                return await receive()

            start: Message | None = None
            response_chunks: list[bytes] = []

            async def capture(message: Message) -> None:
                nonlocal start
                if message["type"] == "http.response.start":
                    start = message
                elif message["type"] == "http.response.body":
                    response_chunks.append(message.get("body", b""))

            try:
                await self.app(scope, replay_receive, capture)
            except Exception:
                db.delete(db.get(IdempotencyRecord, key))
                db.commit()
                raise
            status = start["status"] if start else 500
            response_body = b"".join(response_chunks)
            if 200 <= status < 300:
                stored = db.get(IdempotencyRecord, key)
                if stored is not None:
                    stored.response_status = status
                    stored.response_body = response_body.decode("utf-8", "replace")
                    db.commit()
            else:
                stored = db.get(IdempotencyRecord, key)
                if stored is not None:
                    db.delete(stored)
                    db.commit()
            if start is not None:
                await send(start)
            await send({"type": "http.response.body", "body": response_body, "more_body": False})
        finally:
            db.close()

    @staticmethod
    async def _respond(send: Send, status: int, body: bytes) -> None:
        await send({"type": "http.response.start", "status": status, "headers": [(b"content-type", b"application/json")]})
        await send({"type": "http.response.body", "body": body, "more_body": False})
