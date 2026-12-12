from app.api.v1 import auth as auth_api
from datetime import timedelta


def test_business_api_requires_a_valid_sign_in(client):
    client.headers.pop("Authorization", None)
    assert client.get("/api/v1/vehicles").status_code == 401
    login = client.post("/api/v1/auth/login", json={
        "email": "admin@example.com",
        "password": "test-password-123",
    })
    assert login.status_code == 200
    token = login.json()["access_token"]
    assert client.get("/api/v1/vehicles", headers={"Authorization": f"Bearer {token}"}).status_code == 200
    assert client.get("/api/v1/vehicles", headers={"Authorization": "Bearer invalid.token"}).status_code == 401


def test_admin_invites_workspace_user_for_email_verification(client, monkeypatch):
    monkeypatch.setattr(auth_api, "send_verification_code", lambda *_args: None)
    response = client.post("/api/v1/auth/users", json={
        "email": "operator@example.com",
        "display_name": "Fleet Operator",
        "role": "user",
    })
    assert response.status_code == 201
    assert response.json()["role"] == "user"
    assert response.json()["email_verified"] is False


def test_registration_requires_code_and_creates_isolated_workspace(client, monkeypatch):
    sent = {}
    monkeypatch.setattr(auth_api, "send_verification_code", lambda email, _name, code: sent.update(email=email, code=code))

    response = client.post("/api/v1/auth/register", json={
        "email": "owner-one@example.com",
        "display_name": "Owner One",
        "password": "strong-password-123",
    })
    assert response.status_code == 202
    assert client.post("/api/v1/auth/login", json={
        "email": "owner-one@example.com", "password": "strong-password-123"
    }).status_code == 403

    verified = client.post("/api/v1/auth/verify-email", json={
        "email": sent["email"], "code": sent["code"]
    })
    assert verified.status_code == 200
    first_token = verified.json()["access_token"]
    first_headers = {"Authorization": f"Bearer {first_token}"}
    vehicle = client.post("/api/v1/vehicles", headers=first_headers, json={
        "registration": "AAA001", "make": "MxM", "model": "Van", "year": 2024
    })
    assert vehicle.status_code == 201

    second_sent = {}
    monkeypatch.setattr(auth_api, "send_verification_code", lambda email, _name, code: second_sent.update(email=email, code=code))
    client.post("/api/v1/auth/register", json={
        "email": "owner-two@example.com",
        "display_name": "Owner Two",
        "password": "strong-password-456",
    })
    second = client.post("/api/v1/auth/verify-email", json={
        "email": second_sent["email"], "code": second_sent["code"]
    })
    second_headers = {"Authorization": f"Bearer {second.json()['access_token']}"}
    assert client.get("/api/v1/vehicles", headers=second_headers).json() == []
    assert client.get(f"/api/v1/vehicles/{vehicle.json()['id']}", headers=second_headers).status_code == 404


def test_incorrect_email_code_is_rejected_then_valid_code_works(client, monkeypatch):
    sent = {}
    monkeypatch.setattr(auth_api, "send_verification_code", lambda email, _name, code: sent.update(email=email, code=code))
    client.post("/api/v1/auth/register", json={
        "email": "codes@example.com", "display_name": "Code User",
        "password": "strong-password-789",
    })
    invalid = client.post("/api/v1/auth/verify-email", json={
        "email": sent["email"], "code": "000000" if sent["code"] != "000000" else "000001"
    })
    assert invalid.status_code == 400
    verified = client.post("/api/v1/auth/verify-email", json={
        "email": sent["email"], "code": sent["code"]
    })
    assert verified.status_code == 200


def test_expired_code_requires_resend(client, monkeypatch):
    sent = {}
    monkeypatch.setattr(auth_api, "send_verification_code", lambda email, _name, code: sent.update(email=email, code=code))
    client.post("/api/v1/auth/register", json={
        "email": "expired@example.com", "display_name": "Expired User",
        "password": "strong-password-789",
    })
    now = auth_api._now
    monkeypatch.setattr(auth_api, "_now", lambda: now() + timedelta(minutes=16))
    response = client.post("/api/v1/auth/verify-email", json={
        "email": sent["email"], "code": sent["code"]
    })
    assert response.status_code == 400


def test_invited_user_verifies_and_sets_password(client, monkeypatch):
    sent = {}
    monkeypatch.setattr(auth_api, "send_verification_code", lambda email, _name, code: sent.update(email=email, code=code))
    invite = client.post("/api/v1/auth/users", json={
        "email": "invitee@example.com", "display_name": "Invitee", "role": "user"
    })
    assert invite.status_code == 201
    verified = client.post("/api/v1/auth/verify-email", json={
        "email": sent["email"], "code": sent["code"],
        "password": "invited-password-123",
    })
    assert verified.status_code == 200
    login = client.post("/api/v1/auth/login", json={
        "email": sent["email"], "password": "invited-password-123"
    })
    assert login.status_code == 200


def test_verification_resend_cooldown(client, monkeypatch):
    monkeypatch.setattr(auth_api, "send_verification_code", lambda *_args: None)
    client.post("/api/v1/auth/register", json={
        "email": "resend@example.com", "display_name": "Resend User",
        "password": "strong-password-789",
    })
    response = client.post("/api/v1/auth/resend-verification", json={"email": "resend@example.com"})
    assert response.status_code == 429
