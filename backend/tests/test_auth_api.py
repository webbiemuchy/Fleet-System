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


def test_admin_can_provision_a_user(client):
    response = client.post("/api/v1/auth/users", json={
        "email": "operator@example.com",
        "display_name": "Fleet Operator",
        "password": "new-password-123",
        "role": "user",
    })
    assert response.status_code == 201
    assert response.json()["role"] == "user"
    assert "password_hash" not in response.json()
