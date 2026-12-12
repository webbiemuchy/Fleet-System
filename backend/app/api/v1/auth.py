import hashlib
import hmac
import secrets
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.auth import create_access_token, get_current_user, hash_password, require_admin, verify_password
from app.core.config import settings
from app.core.database import get_db
from app.core.email import send_verification_code
from app.models.organization import Organization
from app.models.user import User
from app.schemas.auth import AuthResponse, EmailCodeRequest, EmailRequest, LoginRequest, RegistrationCreate, UserCreate, UserRead

router = APIRouter(prefix="/auth", tags=["authentication"])
CODE_LIFETIME = timedelta(minutes=15)
RESEND_COOLDOWN = timedelta(seconds=60)
SEND_WINDOW = timedelta(hours=1)
MAX_SENDS_PER_WINDOW = 5
MAX_CODE_ATTEMPTS = 5


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _aware(value: datetime | None) -> datetime | None:
    if value is not None and value.tzinfo is None:
        return value.replace(tzinfo=timezone.utc)
    return value


def _code_hash(code: str) -> str:
    return hmac.new(settings.jwt_secret.encode(), code.encode(), hashlib.sha256).hexdigest()


def _issue_code(user: User) -> str:
    now = _now()
    window_started = _aware(user.verification_window_started_at)
    if window_started is None or now - window_started >= SEND_WINDOW:
        user.verification_window_started_at = now
        user.verification_send_count = 0
    last_sent = _aware(user.verification_sent_at)
    if last_sent is not None and now - last_sent < RESEND_COOLDOWN:
        raise HTTPException(status_code=429, detail="Wait a minute before requesting another code.")
    if user.verification_send_count >= MAX_SENDS_PER_WINDOW:
        raise HTTPException(status_code=429, detail="Too many verification emails. Try again later.")
    code = f"{secrets.randbelow(1_000_000):06d}"
    user.verification_code_hash = _code_hash(code)
    user.verification_expires_at = now + CODE_LIFETIME
    user.verification_attempts = 0
    user.verification_sent_at = now
    user.verification_send_count += 1
    return code


def _send_code(user: User, code: str) -> None:
    try:
        send_verification_code(user.email, user.display_name, code)
    except Exception as error:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="We could not send the verification email. Check your email address or try again later.",
        ) from error


@router.post("/register", response_model=AuthResponse, status_code=status.HTTP_201_CREATED)
def register(payload: RegistrationCreate, db: Session = Depends(get_db)) -> AuthResponse:
    email = payload.email.strip().lower()
    if db.scalar(select(User.id).where(User.email == email)) is not None:
        raise HTTPException(status_code=409, detail="An account with that email already exists.")
    organization = Organization(name=f"{payload.display_name.strip()}'s Fleet")
    db.add(organization)
    db.flush()
    user = User(
        organization_id=organization.id,
        email=email,
        display_name=payload.display_name.strip(),
        password_hash=hash_password(payload.password),
        role="admin",
        # Email delivery is temporarily disabled while the app is being tested.
        email_verified=True,
    )
    db.add(user)
    try:
        db.commit()
    except IntegrityError as error:
        db.rollback()
        raise HTTPException(status_code=409, detail="An account with that email already exists.") from error
    db.refresh(user)
    return AuthResponse(access_token=create_access_token(user), user=UserRead.model_validate(user))


@router.post("/verify-email", response_model=AuthResponse)
def verify_email(payload: EmailCodeRequest, db: Session = Depends(get_db)) -> AuthResponse:
    email = payload.email.strip().lower()
    user = db.scalar(select(User).where(User.email == email))
    if user is None or user.email_verified or user.verification_code_hash is None:
        raise HTTPException(status_code=400, detail="The verification code is invalid or expired.")
    if user.verification_attempts >= MAX_CODE_ATTEMPTS:
        raise HTTPException(status_code=429, detail="Too many incorrect codes. Request a new code.")
    expires = _aware(user.verification_expires_at)
    if expires is None or expires <= _now():
        raise HTTPException(status_code=400, detail="The verification code is invalid or expired.")
    if not hmac.compare_digest(user.verification_code_hash, _code_hash(payload.code)):
        user.verification_attempts += 1
        db.commit()
        raise HTTPException(status_code=400, detail="The verification code is invalid or expired.")
    if user.password_hash is None:
        if payload.password is None:
            raise HTTPException(status_code=422, detail="Set a password to finish creating your account.")
        user.password_hash = hash_password(payload.password)
    user.email_verified = True
    user.verification_code_hash = None
    user.verification_expires_at = None
    db.commit()
    db.refresh(user)
    return AuthResponse(access_token=create_access_token(user), user=UserRead.model_validate(user))


@router.post("/resend-verification", status_code=status.HTTP_202_ACCEPTED)
def resend_verification(payload: EmailRequest, db: Session = Depends(get_db)) -> dict[str, str]:
    user = db.scalar(select(User).where(User.email == payload.email.strip().lower()))
    if user is None or user.email_verified:
        return {"detail": "If the account can receive a verification email, a code will be sent."}
    code = _issue_code(user)
    db.commit()
    _send_code(user, code)
    return {"detail": "If the account can receive a verification email, a code will be sent."}


@router.post("/login", response_model=AuthResponse)
def login(payload: LoginRequest, db: Session = Depends(get_db)) -> AuthResponse:
    user = db.scalar(select(User).where(User.email == payload.email.strip().lower()))
    if user is None or user.password_hash is None or not verify_password(payload.password, user.password_hash):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Email or password is incorrect.")
    # Allow existing accounts created before email delivery was configured to sign in.
    if not user.email_verified:
        user.email_verified = True
        db.commit()
        db.refresh(user)
    return AuthResponse(access_token=create_access_token(user), user=UserRead.model_validate(user))


@router.get("/me", response_model=UserRead)
def me(user: User = Depends(get_current_user)) -> UserRead:
    return UserRead.model_validate(user)


@router.get("/users", response_model=list[UserRead])
def list_users(user: User = Depends(require_admin), db: Session = Depends(get_db)) -> list[UserRead]:
    return [UserRead.model_validate(item) for item in db.scalars(
        select(User).where(User.organization_id == user.organization_id).order_by(User.id)
    ).all()]


@router.post("/users", response_model=UserRead, status_code=status.HTTP_201_CREATED)
def create_user(
    payload: UserCreate,
    admin: User = Depends(require_admin),
    db: Session = Depends(get_db),
) -> UserRead:
    email = payload.email.strip().lower()
    if db.scalar(select(User.id).where(User.email == email)) is not None:
        raise HTTPException(status_code=409, detail="An account with that email already exists.")
    user = User(
        organization_id=admin.organization_id,
        email=email,
        display_name=payload.display_name.strip(),
        password_hash=None,
        role=payload.role,
        email_verified=False,
    )
    db.add(user)
    code = _issue_code(user)
    try:
        db.commit()
    except IntegrityError as error:
        db.rollback()
        raise HTTPException(status_code=409, detail="An account with that email already exists.") from error
    _send_code(user, code)
    return UserRead.model_validate(user)
