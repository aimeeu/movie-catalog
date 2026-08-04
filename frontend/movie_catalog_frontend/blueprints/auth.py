from flask import Blueprint, current_app, flash, redirect, render_template, request, session, url_for

from ..api_client import BackendClient, BackendError

bp = Blueprint("auth", __name__)


def get_backend_client():
    return BackendClient(current_app.config["BACKEND_API_URL"])


@bp.route("/login", methods=["GET", "POST"])
def login():
    if request.method == "POST":
        username = request.form.get("username", "")
        password = request.form.get("password", "")
        try:
            result = get_backend_client().login(username, password)
        except BackendError:
            flash("Invalid username or password.", category="error")
            return render_template("login.html")

        session["auth_token"] = result["token"]
        session["username"] = result["user"]["username"]
        flash(f"Welcome, {session['username']}.")
        return redirect(url_for("catalog.index"))

    return render_template("login.html")


@bp.route("/logout")
def logout():
    session.clear()
    flash("You have been logged out.")
    return redirect(url_for("catalog.index"))
