import pytest
import requests_mock

from movie_catalog_frontend import create_app

BACKEND_URL = "http://backend.test"


@pytest.fixture
def app():
    application = create_app("movie_catalog_frontend.config.TestingConfig")
    return application


@pytest.fixture
def client(app):
    return app.test_client()


@pytest.fixture
def mock_backend():
    with requests_mock.Mocker() as m:
        yield m


CATEGORY = {"category_idnt": 1, "name": "Kids"}
MOVIE = {
    "movie_idnt": 1,
    "title": "Toy Story",
    "description": "Toys come to life",
    "poster_img_url": "http://example.com/poster.jpg",
    "trailer_url": "http://example.com/trailer",
    "category": CATEGORY,
    "created_by_username": "admin",
    "create_dt": "2026-01-01T00:00:00",
    "modify_dt": "2026-01-01T00:00:00",
}
