from .conftest import BACKEND_URL, CATEGORY, MOVIE


def _log_in(client):
    with client.session_transaction() as session:
        session["auth_token"] = "abc123"
        session["username"] = "admin"


def test_add_movie_requires_login(client):
    resp = client.get("/add")
    assert resp.status_code == 302
    assert resp.headers["Location"] == "/login"


def test_add_movie_get_form(client, mock_backend):
    _log_in(client)
    mock_backend.get(f"{BACKEND_URL}/api/categories", json=[CATEGORY])

    resp = client.get("/add")
    assert resp.status_code == 200
    assert b"Add Movie" in resp.data


def test_add_movie_post_success(client, mock_backend):
    _log_in(client)
    mock_backend.get(f"{BACKEND_URL}/api/categories", json=[CATEGORY])
    mock_backend.post(f"{BACKEND_URL}/api/movies", json=MOVIE, status_code=201)

    resp = client.post(
        "/add",
        data={
            "title": "Toy Story",
            "dd_category": "1",
            "desc": "Toys come to life",
            "poster_img_url": "http://example.com/poster.jpg",
            "trailer_url": "http://example.com/trailer",
        },
    )
    assert resp.status_code == 302
    assert resp.headers["Location"] == "/"

    sent = mock_backend.request_history[-1]
    assert sent.headers["Authorization"] == "Bearer abc123"


def test_add_movie_expired_session_redirects_to_login(client, mock_backend):
    _log_in(client)
    mock_backend.get(f"{BACKEND_URL}/api/categories", json=[CATEGORY])
    mock_backend.post(
        f"{BACKEND_URL}/api/movies", status_code=401, json={"error": "Token expired"}
    )

    resp = client.post(
        "/add",
        data={
            "title": "Toy Story",
            "dd_category": "1",
            "desc": "d",
            "poster_img_url": "http://example.com/p.jpg",
            "trailer_url": "http://example.com/t",
        },
    )
    assert resp.status_code == 302
    assert resp.headers["Location"] == "/login"

    with client.session_transaction() as session:
        assert "auth_token" not in session


def test_edit_movie_requires_login(client):
    resp = client.get("/edit/1")
    assert resp.status_code == 302
    assert resp.headers["Location"] == "/login"


def test_edit_movie_get_form(client, mock_backend):
    _log_in(client)
    mock_backend.get(f"{BACKEND_URL}/api/categories", json=[CATEGORY])
    mock_backend.get(f"{BACKEND_URL}/api/movies/1", json=MOVIE)

    resp = client.get("/edit/1")
    assert resp.status_code == 200
    assert b"Edit Movie" in resp.data
    assert b"admin" in resp.data


def test_delete_movie_requires_login(client):
    resp = client.get("/delete/1")
    assert resp.status_code == 302
    assert resp.headers["Location"] == "/login"


def test_delete_movie_get_confirm(client, mock_backend):
    _log_in(client)
    mock_backend.get(f"{BACKEND_URL}/api/movies/1", json=MOVIE)

    resp = client.get("/delete/1")
    assert resp.status_code == 200
    assert b"delete Toy Story" in resp.data


def test_delete_movie_post_success(client, mock_backend):
    _log_in(client)
    mock_backend.delete(f"{BACKEND_URL}/api/movies/1", status_code=204)

    resp = client.post("/delete/1")
    assert resp.status_code == 302
    assert resp.headers["Location"] == "/"
