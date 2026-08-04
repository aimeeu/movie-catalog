from itsdangerous import URLSafeTimedSerializer
from werkzeug.security import check_password_hash, generate_password_hash


def hash_password(password):
    return generate_password_hash(password)


def verify_password(password, password_hash):
    return check_password_hash(password_hash, password)


def _serializer(app):
    return URLSafeTimedSerializer(app.config["SECRET_KEY"], salt="movie-catalog-auth")


def issue_token(app, user):
    return _serializer(app).dumps({"user_id": user.id})


def verify_token(app, token):
    data = _serializer(app).loads(token, max_age=app.config["TOKEN_MAX_AGE_SECONDS"])
    return data["user_id"]
