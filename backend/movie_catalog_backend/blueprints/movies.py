from datetime import datetime, timezone

from flask import Blueprint, g, jsonify, request

from ..decorators import token_required
from ..extensions import db
from ..models import Category, Movie

bp = Blueprint("movies", __name__)


@bp.route("")
def list_movies():
    query = Movie.query
    category_id = request.args.get("category_id", type=int)
    if category_id is not None:
        query = query.filter_by(category_idnt=category_id)

    query = query.order_by(Movie.modify_dt.desc())

    limit = request.args.get("limit", type=int)
    if limit is not None:
        query = query.limit(limit)

    return jsonify([m.serialize for m in query.all()])


@bp.route("/<int:movie_id>")
def get_movie(movie_id):
    movie = db.session.get(Movie, movie_id)
    if movie is None:
        return jsonify(error="Movie not found"), 404
    return jsonify(movie.serialize)


@bp.route("", methods=["POST"])
@token_required
def create_movie():
    data = request.get_json(silent=True) or {}
    error = _validate_movie_payload(data)
    if error:
        return jsonify(error=error), 400

    movie = Movie(
        title=data["title"],
        description=data["description"],
        poster_img_url=data["poster_img_url"],
        trailer_url=data["trailer_url"],
        category_idnt=data["category_idnt"],
        user=g.current_user,
    )
    db.session.add(movie)
    db.session.commit()
    return jsonify(movie.serialize), 201


@bp.route("/<int:movie_id>", methods=["PUT"])
@token_required
def update_movie(movie_id):
    movie = db.session.get(Movie, movie_id)
    if movie is None:
        return jsonify(error="Movie not found"), 404

    data = request.get_json(silent=True) or {}
    error = _validate_movie_payload(data)
    if error:
        return jsonify(error=error), 400

    movie.title = data["title"]
    movie.description = data["description"]
    movie.poster_img_url = data["poster_img_url"]
    movie.trailer_url = data["trailer_url"]
    movie.category_idnt = data["category_idnt"]
    movie.modify_dt = datetime.now(timezone.utc)
    db.session.commit()
    return jsonify(movie.serialize)


@bp.route("/<int:movie_id>", methods=["DELETE"])
@token_required
def delete_movie(movie_id):
    movie = db.session.get(Movie, movie_id)
    if movie is None:
        return jsonify(error="Movie not found"), 404

    db.session.delete(movie)
    db.session.commit()
    return "", 204


def _validate_movie_payload(data):
    required = ("title", "description", "poster_img_url", "trailer_url", "category_idnt")
    missing = [field for field in required if not data.get(field)]
    if missing:
        return f"Missing required field(s): {', '.join(missing)}"

    if db.session.get(Category, data["category_idnt"]) is None:
        return "Unknown category_idnt"

    return None
