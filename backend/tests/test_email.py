import base64
import json
from email import policy
from email.parser import BytesParser

from app.core import email as email_service
from app.core.email import _build_verification_message


def test_verification_email_is_branded_html_with_plain_text_alternative():
    message = _build_verification_message(
        "fleet-owner@example.com", "Alex <Admin>", "012345"
    )

    assert message["Subject"] == "Your MxM Management verification code"
    assert message["From"] == "MxM Fleet Management <mxmfleetmanagement@gmail.com>"
    assert message.get_content_type() == "multipart/alternative"
    assert "012345" in message.get_body(preferencelist=("plain",)).get_content()
    html_body = message.get_body(preferencelist=("html",)).get_content()
    assert "MxM Fleet Management" in html_body
    assert "012345" in html_body
    assert "Alex &lt;Admin&gt;" in html_body
    assert "15 minutes" in html_body


def test_sender_uses_gmail_https_api_with_plain_and_html_content(monkeypatch):
    monkeypatch.setattr(email_service.settings, "google_oauth_client_id", "client-id")
    monkeypatch.setattr(email_service.settings, "google_oauth_client_secret", "client-secret")
    monkeypatch.setattr(email_service.settings, "google_oauth_refresh_token", "refresh-token")
    requests = []

    class FakeResponse:
        status = 200

        def __init__(self, body):
            self._body = body

        def __enter__(self):
            return self

        def __exit__(self, *_args):
            return None

        def read(self):
            return self._body

    def fake_urlopen(request, timeout):
        requests.append((request, timeout))
        if request.full_url == email_service._TOKEN_URL:
            return FakeResponse(b'{"access_token":"access-token"}')
        return FakeResponse(b'{"id":"sent-message"}')

    monkeypatch.setattr(email_service, "urlopen", fake_urlopen)
    email_service.send_verification_code("recipient@example.com", "Fleet Owner", "012345")

    assert len(requests) == 2
    send_request, timeout = requests[1]
    assert send_request.full_url == email_service._SEND_URL
    assert send_request.get_header("Authorization") == "Bearer access-token"
    assert timeout == email_service._TIMEOUT_SECONDS
    payload = json.loads(send_request.data)
    raw_message = base64.urlsafe_b64decode(payload["raw"] + "==")
    message = BytesParser(policy=policy.default).parsebytes(raw_message)
    assert message["To"] == "recipient@example.com"
    assert "012345" in message.get_body(preferencelist=("plain",)).get_content()
    assert "012345" in message.get_body(preferencelist=("html",)).get_content()
