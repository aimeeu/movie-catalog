import os
import secrets

from .auth import hash_password
from .extensions import db
from .models import Category, Movie, User


def load_data():
    if User.query.filter_by(username="admin").first():
        return False, None

    admin, generated_password = _create_admin_user()
    categories = _create_categories(admin)
    _create_movies(admin, categories)
    db.session.commit()
    return True, generated_password


def _create_admin_user():
    password = os.environ.get("SEED_ADMIN_PASSWORD")
    generated_password = None
    if not password:
        password = secrets.token_urlsafe(12)
        generated_password = password

    admin = User(username="admin", password_hash=hash_password(password))
    db.session.add(admin)
    return admin, generated_password
    return admin


def _create_categories(admin):
    names = ["Drama", "Science Fiction", "Action", "Kids", "Horror", "Fantasy", "Comedy"]
    categories = {}
    for name in names:
        category = Category(name=name, user=admin)
        db.session.add(category)
        categories[name.lower().replace(" ", "")] = category
    return categories


def _create_movies(admin, categories):
    movies = [
        dict(
            title="Toy Story",
            description="A story of a boy and his toys that come to life",
            poster_img_url="http://upload.wikimedia.org/wikipedia/en/1/13/Toy_Story.jpg",
            trailer_url="https://www.youtube.com/watch?v=4KPTXpQehio",
            category=categories["kids"],
        ),
        dict(
            title="Avatar",
            description="A marine on an alien planet infiltrates the local lifeforms",
            poster_img_url="http://upload.wikimedia.org/wikipedia/id/b/b0/Avatar-Teaser-Poster.jpg",
            trailer_url="https://www.youtube.com/watch?v=d1_JBMrrYw8",
            category=categories["action"],
        ),
        dict(
            title="Ratatouille",
            description="A rat is a chef in Paris",
            poster_img_url="http://upload.wikimedia.org/wikipedia/en/5/50/RatatouillePoster.jpg",
            trailer_url="https://www.youtube.com/watch?v=1yKqLNnxGZw",
            category=categories["kids"],
        ),
        dict(
            title="Midnight in Paris",
            description="Going back in time to meet authors",
            poster_img_url="http://upload.wikimedia.org/wikipedia/en/9/9f/Midnight_in_Paris_Poster.jpg",
            trailer_url="https://www.youtube.com/watch?v=irLRpuUx3jk",
            category=categories["drama"],
        ),
        dict(
            title="Hunger Games",
            description=(
                "Katniss Everdeen voluntarily takes her younger sister's place in the "
                "Hunger Games: a televised competition in which two teenagers from each "
                "of the twelve Districts of Panem are chosen at random to fight to the "
                "death."
            ),
            poster_img_url="http://upload.wikimedia.org/wikipedia/en/4/42/HungerGamesPoster.jpg",
            trailer_url="https://www.youtube.com/watch?v=GWU-xLViib0",
            category=categories["action"],
        ),
        dict(
            title="Incredibles 2",
            description=(
                "Bob Parr (Mr. Incredible) is left to care for the kids while Helen "
                "(Elastigirl) is out saving the world"
            ),
            poster_img_url=(
                "https://m.media-amazon.com/images/M/MV5BMTEzNzY0OTg0NTdeQTJeQWpwZ15B"
                "bWU4MDU3OTg3MjUz._V1_SY1000_CR0,0,674,1000_AL_.jpg"
            ),
            trailer_url="https://www.youtube.com/watch?v=ZJDMWVZta3M",
            category=categories["kids"],
        ),
        dict(
            title="Stargate",
            description=(
                "An interstellar teleportation device, found in Egypt, leads to a planet "
                "with humans resembling ancient Egyptians who worship the god Ra."
            ),
            poster_img_url=(
                "https://m.media-amazon.com/images/M/MV5BYWEyYTQzNzQtZTg5OS00NDhkLTg1"
                "NjYtMzA5Y2MyYjYzNWQ5L2ltYWdlL2ltYWdlXkEyXkFqcGdeQXVyNTAyODkwOQ@@._V1_.jpg"
            ),
            trailer_url="https://www.youtube.com/watch?v=_mucMCddPy0",
            category=categories["sciencefiction"],
        ),
        dict(
            title="Requiem for a Dream",
            description=(
                "The drug-induced utopias of four Coney Island people are shattered when "
                "their addictions run deep."
            ),
            poster_img_url=(
                "https://m.media-amazon.com/images/M/MV5BOTdiNzJlOWUtNWMwNS00NmFlLWI0"
                "YTEtZmI3YjIzZWUyY2Y3XkEyXkFqcGdeQXVyNjU0OTQ0OTY@._V1_SY1000_CR0,0,666,"
                "1000_AL_.jpg"
            ),
            trailer_url="https://www.youtube.com/watch?v=0nU7dC9bIDg",
            category=categories["drama"],
        ),
    ]

    for movie_data in movies:
        db.session.add(Movie(user=admin, **movie_data))
