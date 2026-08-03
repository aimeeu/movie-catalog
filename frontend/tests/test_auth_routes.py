from .conftest import BACKEND_URL


def test_login_page(client):
    resp = client.get("/login")
    assert resp.status_code == 200
    assert b"Log In" in resp.data


def test_login_success(client, mock_backend):
    mock_backend.post(
        f"{BACKEND_URL}/api/auth/login",
        json={
            "token": "abc123",
            "expires_in": 3600,
            "user": {"id": 1, "username": "admin"},
        },
    )

    resp = client.post(
        "/login", data={"username": "admin", "password": "admin123"}
    )
    assert resp.status_code == 302
    assert resp.headers["Location"] == "/"

    with client.session_transaction() as session:
        assert session["auth_token"] == "abc123"
        assert session["username"] == "admin"


def test_login_failure(client, mock_backend):
    mock_backend.post(
        f"{BACKEND_URL}/api/auth/login",
        status_code=401,
        json={"error": "Invalid credentials"},
    )

    resp = client.post("/login", data={"username": "admin", "password": "wrong"})
    assert resp.status_code == 200
    assert b"Invalid username or password" in resp.data

    with client.session_transaction() as session:
        assert "auth_token" not in session


def test_logout_clears_session(client):
    with client.session_transaction() as session:
        session["auth_token"] = "abc123"
        session["username"] = "admin"

    resp = client.get("/logout")
    assert resp.status_code == 302

    with client.session_transaction() as session:
        assert "auth_token" not in session
