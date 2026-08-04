def auth_headers(token):
    return {"Authorization": f"Bearer {token}"}


def test_list_movies(client, seeded):
    resp = client.get("/api/movies")
    assert resp.status_code == 200
    body = resp.get_json()
    assert len(body) == 1
    assert body[0]["title"] == "Toy Story"


def test_list_movies_filtered_by_category(client, seeded):
    resp = client.get(f"/api/movies?category_id={seeded['category_id']}")
    assert resp.status_code == 200
    assert len(resp.get_json()) == 1

    resp = client.get("/api/movies?category_id=9999")
    assert resp.status_code == 200
    assert resp.get_json() == []


def test_list_movies_limit(client, seeded):
    resp = client.get("/api/movies?limit=0")
    assert resp.status_code == 200
    assert resp.get_json() == []


def test_get_movie(client, seeded):
    resp = client.get(f"/api/movies/{seeded['movie_id']}")
    assert resp.status_code == 200
    assert resp.get_json()["title"] == "Toy Story"


def test_get_movie_not_found(client, seeded):
    resp = client.get("/api/movies/9999")
    assert resp.status_code == 404


def test_create_movie(client, seeded, auth_token):
    payload = {
        "title": "Ratatouille",
        "description": "A rat is a chef in Paris",
        "poster_img_url": "http://example.com/rata.jpg",
        "trailer_url": "http://example.com/rata-trailer",
        "category_idnt": seeded["category_id"],
    }
    resp = client.post("/api/movies", json=payload, headers=auth_headers(auth_token))
    assert resp.status_code == 201
    assert resp.get_json()["title"] == "Ratatouille"

    resp = client.get("/api/movies")
    assert len(resp.get_json()) == 2


def test_create_movie_missing_field(client, seeded, auth_token):
    payload = {"title": "Missing fields"}
    resp = client.post("/api/movies", json=payload, headers=auth_headers(auth_token))
    assert resp.status_code == 400


def test_create_movie_unknown_category(client, seeded, auth_token):
    payload = {
        "title": "Orphan Movie",
        "description": "desc",
        "poster_img_url": "http://example.com/x.jpg",
        "trailer_url": "http://example.com/x",
        "category_idnt": 9999,
    }
    resp = client.post("/api/movies", json=payload, headers=auth_headers(auth_token))
    assert resp.status_code == 400


def test_update_movie(client, seeded, auth_token):
    payload = {
        "title": "Toy Story Updated",
        "description": "desc",
        "poster_img_url": "http://example.com/x.jpg",
        "trailer_url": "http://example.com/x",
        "category_idnt": seeded["category_id"],
    }
    resp = client.put(
        f"/api/movies/{seeded['movie_id']}",
        json=payload,
        headers=auth_headers(auth_token),
    )
    assert resp.status_code == 200
    assert resp.get_json()["title"] == "Toy Story Updated"


def test_update_movie_not_found(client, seeded, auth_token):
    payload = {
        "title": "x",
        "description": "x",
        "poster_img_url": "http://example.com/x.jpg",
        "trailer_url": "http://example.com/x",
        "category_idnt": seeded["category_id"],
    }
    resp = client.put(
        "/api/movies/9999", json=payload, headers=auth_headers(auth_token)
    )
    assert resp.status_code == 404


def test_delete_movie(client, seeded, auth_token):
    resp = client.delete(
        f"/api/movies/{seeded['movie_id']}", headers=auth_headers(auth_token)
    )
    assert resp.status_code == 204

    resp = client.get(f"/api/movies/{seeded['movie_id']}")
    assert resp.status_code == 404


def test_delete_movie_not_found(client, seeded, auth_token):
    resp = client.delete("/api/movies/9999", headers=auth_headers(auth_token))
    assert resp.status_code == 404


def test_delete_movie_requires_auth(client, seeded):
    resp = client.delete(f"/api/movies/{seeded['movie_id']}")
    assert resp.status_code == 401
