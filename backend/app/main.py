from fastapi import Depends, FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.api.v1.router import api_router
from app.api.v1.auth import router as auth_router
from app.core.auth import get_current_user
from app.core.config import settings
from app.core.idempotency import IdempotencyMiddleware

app = FastAPI(
    title="MxM Fleet API",
    version="1.0.0",
    description="Fleet, fuel and vehicle management system API",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=[origin.strip() for origin in settings.cors_origins.split(",")],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)
app.add_middleware(IdempotencyMiddleware)

app.include_router(api_router, prefix="/api/v1", dependencies=[Depends(get_current_user)])
app.include_router(auth_router, prefix="/api/v1")


@app.get("/health")
def health():
    return {"status": "ok"}
