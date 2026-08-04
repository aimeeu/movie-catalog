def test_login_success(client, seeded):
    resp = client.post(
        "/api/auth/login", json={"username": "admin", "password": "admin123"}
    )
    assert resp.status_code == 200
    body = resp.get_json()
    assert body["token"]
    assert body["user"]["username"] == "admin"


def test_login_wrong_password(client, seeded):
    resp = client.post(
        "/api/auth/login", json={"username": "admin", "password": "wrong"}
    )
    assert resp.status_code == 401


def test_login_unknown_user(client, seeded):
    resp = client.post(
        "/api/auth/login", json={"username": "nobody", "password": "admin123"}
    )
    assert resp.status_code == 401


def test_login_missing_fields(client):
    resp = client.post("/api/auth/login", json={"username": "admin"})
    assert resp.status_code == 400


def test_token_expiry_rejected(app, client, seeded):
    app.config["TOKEN_MAX_AGE_SECONDS"] = 0
    resp = client.post(
        "/api/auth/login", json={"username": "admin", "password": "admin123"}
    )
    token = resp.get_json()["token"]

    import time

    time.sleep(1)

    resp = client.post(
        "/api/movies",
        headers={"Authorization": f"Bearer {token}"},
        json={},
    )
    assert resp.status_code == 401


def test_protected_route_without_token(client):
    resp = client.post("/api/movies", json={})
    assert resp.status_code == 401


def test_protected_route_bad_token(client):
    resp = client.post(
        "/api/movies",
        headers={"Authorization": "Bearer garbage"},
        json={},
    )
    assert resp.status_code == 401
