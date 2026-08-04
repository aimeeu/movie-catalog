import os

from flask import Flask

from .blueprints.auth import bp as auth_bp
from .blueprints.categories import bp as categories_bp
from .blueprints.health import bp as health_bp
from .blueprints.movies import bp as movies_bp
from .cli import register_cli
from .extensions import db


def create_app(config_object=None):
    app = Flask(__name__)
    app.config.from_object(
        config_object
        or os.environ.get("APP_CONFIG", "movie_catalog_backend.config.ProductionConfig")
    )

    db.init_app(app)

    app.register_blueprint(health_bp)
    app.register_blueprint(auth_bp, url_prefix="/api/auth")
    app.register_blueprint(categories_bp, url_prefix="/api/categories")
    app.register_blueprint(movies_bp, url_prefix="/api/movies")

    register_cli(app)

    return app
