import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.core.auth import hash_password
from app.core.database import Base, get_db
from app.main import app
from app.models.user import User
from app.models.organization import Organization


@pytest.fixture
def client():
    engine = create_engine(
        "sqlite://",
        connect_args={"check_same_thread": False},
        poolclass=StaticPool,
    )
    Base.metadata.create_all(bind=engine)
    test_session = sessionmaker(bind=engine, autoflush=False, autocommit=False)
    with test_session() as db:
        organization = Organization(name="Test Fleet")
        db.add(organization)
        db.flush()
        db.add(User(
            organization_id=organization.id,
            email="admin@example.com",
            display_name="Fleet Admin",
            password_hash=hash_password("test-password-123"),
            role="admin",
            email_verified=True,
        ))
        db.commit()

    def override_get_db():
        with test_session() as db:
            yield db

    app.dependency_overrides[get_db] = override_get_db
    with TestClient(app) as test_client:
        session = test_client.post("/api/v1/auth/login", json={
            "email": "admin@example.com",
            "password": "test-password-123",
        })
        assert session.status_code == 200
        test_client.headers["Authorization"] = f"Bearer {session.json()['access_token']}"
        yield test_client
    app.dependency_overrides.clear()
    Base.metadata.drop_all(bind=engine)
    engine.dispose()
