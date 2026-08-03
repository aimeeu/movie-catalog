from functools import wraps

from flask import current_app, g, jsonify, request
from itsdangerous import BadSignature, SignatureExpired

from .auth import verify_token
from .extensions import db
from .models import User


def token_required(view):
    @wraps(view)
    def wrapped(*args, **kwargs):
        auth_header = request.headers.get("Authorization", "")
        if not auth_header.startswith("Bearer "):
            return jsonify(error="Missing bearer token"), 401

        token = auth_header.removeprefix("Bearer ").strip()
        try:
            user_id = verify_token(current_app, token)
        except SignatureExpired:
            return jsonify(error="Token expired"), 401
        except BadSignature:
            return jsonify(error="Invalid token"), 401

        user = db.session.get(User, user_id)
        if user is None:
            return jsonify(error="Invalid token"), 401

        g.current_user = user
        return view(*args, **kwargs)

    return wrapped
