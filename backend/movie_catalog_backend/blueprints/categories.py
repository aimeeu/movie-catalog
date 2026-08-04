from flask import Blueprint, jsonify

from ..models import Category

bp = Blueprint("categories", __name__)


@bp.route("")
def list_categories():
    categories = Category.query.order_by(Category.name).all()
    return jsonify([c.serialize for c in categories])
