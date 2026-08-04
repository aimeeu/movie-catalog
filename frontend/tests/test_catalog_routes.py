from .conftest import BACKEND_URL, CATEGORY, MOVIE


def test_index(client, mock_backend):
    mock_backend.get(f"{BACKEND_URL}/api/categories", json=[CATEGORY])
    mock_backend.get(f"{BACKEND_URL}/api/movies", json=[MOVIE])

    resp = client.get("/")
    assert resp.status_code == 200
    assert b"Toy Story" in resp.data
    assert b"Kids" in resp.data


def test_fetch_movies_for_category(client, mock_backend):
    mock_backend.get(f"{BACKEND_URL}/api/categories", json=[CATEGORY])
    mock_backend.get(f"{BACKEND_URL}/api/movies", json=[MOVIE])

    resp = client.get(f"/{CATEGORY['category_idnt']}")
    assert resp.status_code == 200
    assert b"Kids Movies" in resp.data


def test_fetch_movies_for_unknown_category(client, mock_backend):
    mock_backend.get(f"{BACKEND_URL}/api/categories", json=[CATEGORY])

    resp = client.get("/9999")
    assert resp.status_code == 404


def test_view_movie(client, mock_backend):
    mock_backend.get(f"{BACKEND_URL}/api/movies/1", json=MOVIE)

    resp = client.get("/view/1")
    assert resp.status_code == 200
    assert b"Toy Story" in resp.data
    assert b"admin" in resp.data


def test_view_movie_not_found(client, mock_backend):
    mock_backend.get(f"{BACKEND_URL}/api/movies/9999", status_code=404, json={"error": "not found"})

    resp = client.get("/view/9999")
    assert resp.status_code == 404


def test_view_movie_json(client, mock_backend):
    mock_backend.get(f"{BACKEND_URL}/api/movies/1", json=MOVIE)

    resp = client.get("/view/1/json")
    assert resp.status_code == 200
    assert resp.get_json()["Movie"]["title"] == "Toy Story"


def test_fetch_all_movies_json(client, mock_backend):
    mock_backend.get(f"{BACKEND_URL}/api/movies", json=[MOVIE])

    resp = client.get("/movies/json")
    assert resp.status_code == 200
    assert resp.get_json()["json_list"][0]["title"] == "Toy Story"


def test_healthz(client):
    resp = client.get("/healthz")
    assert resp.status_code == 200
    assert resp.get_json()["status"] == "ok"
