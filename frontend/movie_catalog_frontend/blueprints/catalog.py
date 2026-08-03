from flask import (
    Blueprint,
    abort,
    current_app,
    flash,
    jsonify,
    redirect,
    render_template,
    request,
    session,
    url_for,
)

from ..api_client import BackendClient, BackendError
from ..decorators import login_required

bp = Blueprint("catalog", __name__)

BLANK_MOVIE = {
    "movie_idnt": None,
    "title": "",
    "description": "",
    "poster_img_url": "",
    "trailer_url": "",
}


def get_backend_client():
    return BackendClient(current_app.config["BACKEND_API_URL"])


def _handle_unauthorized(error):
    if error.status_code == 401:
        session.clear()
        flash("Your session has expired. Please log in again.", category="error")
        return redirect(url_for("auth.login"))
    return None


@bp.route("/")
def index():
    client = get_backend_client()
    categories = client.list_categories()
    movies = client.list_movies(limit=10)
    return render_template(
        "index.html",
        categories=categories,
        movies=movies,
        placeholder_txt="Recently Modified Movies",
    )


@bp.route("/<int:category_id>")
def fetch_movies_for(category_id):
    client = get_backend_client()
    categories = client.list_categories()
    selected_category = next(
        (c for c in categories if c["category_idnt"] == category_id), None
    )
    if selected_category is None:
        abort(404)

    movies = client.list_movies(category_id=category_id)
    return render_template(
        "index.html",
        categories=categories,
        movies=movies,
        placeholder_txt=f"{selected_category['name']} Movies",
    )


@bp.route("/view/<int:movie_id>")
def view_movie(movie_id):
    client = get_backend_client()
    try:
        movie = client.get_movie(movie_id)
    except BackendError as error:
        if error.status_code == 404:
            abort(404)
        raise
    return render_template("item_view.html", movie=movie)


@bp.route("/view/<int:movie_id>/json")
def view_movie_json(movie_id):
    client = get_backend_client()
    try:
        movie = client.get_movie(movie_id)
    except BackendError as error:
        if error.status_code == 404:
            abort(404)
        raise
    return jsonify(Movie=movie)


@bp.route("/movies/json")
def fetch_all_movies_json():
    client = get_backend_client()
    return jsonify(json_list=client.list_movies())


@bp.route("/add", methods=["GET", "POST"])
@login_required
def add_movie():
    client = get_backend_client()
    categories = client.list_categories()

    if request.method == "POST":
        payload = _movie_payload_from_form(request.form)
        try:
            movie = client.create_movie(session["auth_token"], payload)
        except BackendError as error:
            redirect_response = _handle_unauthorized(error)
            if redirect_response:
                return redirect_response
            flash(error.message, category="error")
            return render_template(
                "item_edit.html",
                form_title="Add Movie",
                categories=categories,
                movie=request.form,
                display_audit="false",
            )

        flash(f"{movie['title']} added")
        return redirect(url_for("catalog.index"))

    return render_template(
        "item_edit.html",
        form_title="Add Movie",
        categories=categories,
        movie=BLANK_MOVIE,
        display_audit="false",
    )


@bp.route("/edit/<int:movie_id>", methods=["GET", "POST"])
@login_required
def edit_movie(movie_id):
    client = get_backend_client()
    categories = client.list_categories()

    if request.method == "POST":
        payload = _movie_payload_from_form(request.form)
        try:
            movie = client.update_movie(session["auth_token"], movie_id, payload)
        except BackendError as error:
            redirect_response = _handle_unauthorized(error)
            if redirect_response:
                return redirect_response
            flash(error.message, category="error")
            return render_template(
                "item_edit.html",
                form_title="Edit Movie",
                categories=categories,
                movie=request.form,
                display_audit="true",
            )

        flash(f"{movie['title']} updated")
        return redirect(url_for("catalog.index"))

    try:
        movie = client.get_movie(movie_id)
    except BackendError as error:
        if error.status_code == 404:
            abort(404)
        raise

    return render_template(
        "item_edit.html",
        form_title="Edit Movie",
        categories=categories,
        movie=movie,
        display_audit="true",
    )


@bp.route("/delete/<int:movie_id>", methods=["GET", "POST"])
@login_required
def delete_movie(movie_id):
    client = get_backend_client()

    if request.method == "POST":
        try:
            client.delete_movie(session["auth_token"], movie_id)
        except BackendError as error:
            redirect_response = _handle_unauthorized(error)
            if redirect_response:
                return redirect_response
            if error.status_code == 404:
                abort(404)
            raise
        flash("Movie deleted")
        return redirect(url_for("catalog.index"))

    try:
        movie = client.get_movie(movie_id)
    except BackendError as error:
        if error.status_code == 404:
            abort(404)
        raise

    return render_template("item_delete.html", movie=movie)


def _movie_payload_from_form(form):
    return {
        "title": form.get("title", ""),
        "description": form.get("desc", ""),
        "poster_img_url": form.get("poster_img_url", ""),
        "trailer_url": form.get("trailer_url", ""),
        "category_idnt": form.get("dd_category", type=int),
    }
