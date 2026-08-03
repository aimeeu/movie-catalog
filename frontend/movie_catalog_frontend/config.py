import os


class Config:
    SECRET_KEY = os.environ.get("SECRET_KEY", "dev-frontend-secret")
    BACKEND_API_URL = os.environ.get("BACKEND_API_URL", "http://localhost:5001")


class DevelopmentConfig(Config):
    DEBUG = True


class TestingConfig(Config):
    TESTING = True
    SECRET_KEY = "test-secret"
    BACKEND_API_URL = "http://backend.test"


class ProductionConfig(Config):
    pass
