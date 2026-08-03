from flask import Blueprint, current_app, jsonify, request

from ..auth import issue_token, verify_password
from ..extensions import db
from ..models import User

bp = Blueprint("auth", __name__)


@bp.route("/login", methods=["POST"])
def login():
    data = request.get_json(silent=True) or {}
    username = data.get("username")
    password = data.get("password")
    if not username or not password:
        return jsonify(error="username and password are required"), 400

    user = db.session.execute(
        db.select(User).filter_by(username=username)
    ).scalar_one_or_none()
    if user is None or not verify_password(password, user.password_hash):
        return jsonify(error="Invalid credentials"), 401

    token = issue_token(current_app, user)
    return jsonify(
        token=token,
        expires_in=current_app.config["TOKEN_MAX_AGE_SECONDS"],
        user={"id": user.id, "username": user.username},
    )
