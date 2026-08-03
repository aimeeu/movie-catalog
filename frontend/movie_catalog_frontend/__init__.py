import os

from flask import Flask

from .blueprints.auth import bp as auth_bp
from .blueprints.catalog import bp as catalog_bp
from .blueprints.health import bp as health_bp


def create_app(config_object=None):
    app = Flask(__name__)
    app.config.from_object(
        config_object
        or os.environ.get("APP_CONFIG", "movie_catalog_frontend.config.ProductionConfig")
    )

    app.register_blueprint(health_bp)
    app.register_blueprint(auth_bp)
    app.register_blueprint(catalog_bp)

    return app
