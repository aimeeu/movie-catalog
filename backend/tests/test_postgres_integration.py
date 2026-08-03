import os

import pytest

from movie_catalog_backend import create_app
from movie_catalog_backend.extensions import db

pytestmark = pytest.mark.postgres

DATABASE_URL = os.environ.get("TEST_DATABASE_URL")


class _PostgresTestConfig:
    SECRET_KEY = "test-secret"
    TOKEN_MAX_AGE_SECONDS = 3600
    SQLALCHEMY_DATABASE_URI = DATABASE_URL
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True


@pytest.fixture
def pg_app():
    if not DATABASE_URL:
        pytest.skip("TEST_DATABASE_URL not set")

    application = create_app(_PostgresTestConfig)
    with application.app_context():
        db.drop_all()
        db.create_all()
        yield application
        db.session.remove()
        db.drop_all()


def test_seed_and_crud_round_trip(pg_app):
    runner = pg_app.test_cli_runner()
    result = runner.invoke(args=["seed-db"])
    assert result.exit_code == 0

    generated_line = next(
        line for line in result.output.splitlines() if "Generated admin password" in line
    )
    admin_password = generated_line.split(": ", 1)[1]

    client = pg_app.test_client()

    resp = client.get("/api/categories")
    assert len(resp.get_json()) == 7

    resp = client.get("/api/movies")
    movies = resp.get_json()
    assert len(movies) == 8

    login = client.post(
        "/api/auth/login", json={"username": "admin", "password": admin_password}
    )
    assert login.status_code == 200
    token = login.get_json()["token"]
    headers = {"Authorization": f"Bearer {token}"}

    category_id = client.get("/api/categories").get_json()[0]["category_idnt"]
    payload = {
        "title": "Postgres Round Trip",
        "description": "created against real postgres",
        "poster_img_url": "http://example.com/p.jpg",
        "trailer_url": "http://example.com/t",
        "category_idnt": category_id,
    }
    create_resp = client.post("/api/movies", json=payload, headers=headers)
    assert create_resp.status_code == 201
    movie_id = create_resp.get_json()["movie_idnt"]

    update_resp = client.put(
        f"/api/movies/{movie_id}", json={**payload, "title": "Updated"}, headers=headers
    )
    assert update_resp.status_code == 200
    assert update_resp.get_json()["title"] == "Updated"

    delete_resp = client.delete(f"/api/movies/{movie_id}", headers=headers)
    assert delete_resp.status_code == 204

    assert client.get(f"/api/movies/{movie_id}").status_code == 404
