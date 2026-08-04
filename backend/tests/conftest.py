import pytest

from movie_catalog_backend import create_app
from movie_catalog_backend.auth import hash_password
from movie_catalog_backend.extensions import db
from movie_catalog_backend.models import Category, Movie, User


@pytest.fixture
def app():
    application = create_app("movie_catalog_backend.config.TestingConfig")
    with application.app_context():
        db.create_all()
        yield application
        db.drop_all()


@pytest.fixture
def client(app):
    return app.test_client()


@pytest.fixture
def seeded(app):
    with app.app_context():
        user = User(username="admin", password_hash=hash_password("admin123"))
        db.session.add(user)
        category = Category(name="Kids", user=user)
        db.session.add(category)
        db.session.commit()
        movie = Movie(
            title="Toy Story",
            description="Toys come to life",
            poster_img_url="http://example.com/poster.jpg",
            trailer_url="http://example.com/trailer",
            category=category,
            user=user,
        )
        db.session.add(movie)
        db.session.commit()
        return {
            "user_id": user.id,
            "category_id": category.category_idnt,
            "movie_id": movie.movie_idnt,
        }


@pytest.fixture
def auth_token(client, seeded):
    resp = client.post(
        "/api/auth/login", json={"username": "admin", "password": "admin123"}
    )
    return resp.get_json()["token"]
