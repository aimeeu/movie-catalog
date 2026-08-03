# Movie Catalog Architecture and Design

A Flask web application for browsing and managing a catalog of movies, organized
by category. Users authenticate via GitHub OAuth to add, edit, or delete movies.

## Table of Contents

- [Tech Stack](#tech-stack)
- [Project Structure](#project-structure)
- [Data Model](#data-model)
- [URL Routes](#url-routes)
- [Use Case Diagrams](#use-case-diagrams)
- [Sequence Diagrams](#sequence-diagrams)
- [Authentication Flow](#authentication-flow)
- [Template Architecture](#template-architecture)
- [Known Gotchas](#known-gotchas)
- [Local Development Setup](#local-development-setup)

---

## Tech Stack

| Layer | Technology |
| --- | --- |
| Language | Python 3.14 |
| Web framework | Flask |
| ORM | Flask-SQLAlchemy |
| Database | SQLite (`catalog.db`) |
| OAuth / login | Flask-Dance (GitHub provider) + Flask-Login |
| Frontend | Bootstrap 4.1 + Jinja2 templates |
| Dependency manager | pipenv (`Pipfile`) |

---

## Project Structure

```text
movie-catalog/
├── application.py          # Models, routes, OAuth handlers, app factory
├── movie_data.py           # One-time seed data loader
├── Pipfile                 # pipenv dependency manifest
├── Pipfile.lock
├── requirements.txt        # pip dependency list
├── client_secret.json      # GitHub OAuth credentials (not committed)
├── catalog.db              # SQLite database (created at runtime, not committed)
├── static/
│   ├── css/
│   │   └── Footer-Basic.css
│   └── img/
│       ├── beach.jpg
│       └── desk.jpg
├── templates/
│   ├── layout.html         # Base template: nav bar, flash messages, footer
│   ├── index.html          # Home — two-column category + movie list
│   ├── item_view.html      # Movie detail view
│   ├── item_edit.html      # Add movie / Edit movie (shared form)
│   └── item_delete.html    # Delete confirmation
└── docs/
    ├── design.md           # This file
    └── *.png               # Screenshots
```

---

## Data Model

All models extend `flask_sqlalchemy.SQLAlchemy.Model`. The database is SQLite,
stored in `catalog.db` at the project root.

```mermaid
erDiagram
    USER {
        int id PK
        string username
    }
    OAUTH {
        int id PK
        string provider
        string token
        int user_id FK
        string github_user_id
    }
    CATEGORY {
        int category_idnt PK
        string name
        datetime create_dt
        int create_by FK
        datetime modify_dt
    }
    MOVIE {
        int movie_idnt PK
        string title
        string description
        string poster_img_url
        string trailer_url
        datetime create_dt
        int create_by FK
        datetime modify_dt
        int category_idnt FK
    }

    USER ||--o{ OAUTH : "authenticates via"
    USER ||--o{ CATEGORY : "creates"
    USER ||--o{ MOVIE : "creates"
    CATEGORY ||--o{ MOVIE : "contains"
```

### Primary key naming inconsistency

The three domain models use different primary key column names — this is a known
quirk to be aware of when writing queries:

| Model | Primary key column |
| --- | --- |
| `User` | `id` — **must** remain `id`; Flask-Login's `UserMixin` requires it |
| `Category` | `category_idnt` |
| `Movie` | `movie_idnt` |

### Timestamp default caveat

`create_dt` and `modify_dt` on `Category` and `Movie` use
`default=datetime.datetime.now()`. The expression is evaluated **once at class
definition time**, not per row. New rows inserted after startup share the
application start timestamp unless the code explicitly sets the field (which
`add_movie` does for `create_dt`).

---

## URL Routes

| Method | URL | Auth required | Handler | Description |
| --- | --- | --- | --- | --- |
| GET | `/` | No | `index` | Home — recent movies across all categories |
| GET | `/<category_id>` | No | `fetch_movies_for` | Movies in one category |
| GET | `/view/<movie_id>` | No | `view_movie` | Movie detail page |
| GET | `/view/<movie_id>/json` | No | `view_movie_json` | Single movie as JSON |
| GET | `/movies/json` | No | `fetch_all_movies_json` | All movies as JSON list |
| GET/POST | `/add` | **Yes** | `add_movie` | Add a new movie |
| GET/POST | `/edit/<movie_id>` | **Yes** | `edit_movie` | Edit an existing movie |
| GET/POST | `/delete/<movie_id>` | **Yes** | `delete_movie` | Delete confirmation + delete |
| GET | `/logout` | **Yes** | `logout` | Log out and redirect home |
| GET | `/login/github` | No | Flask-Dance | Initiate GitHub OAuth |
| GET | `/login/github/authorized` | No | Flask-Dance | GitHub OAuth callback |

> **Ownership note:** edit and delete routes check `@login_required` but do
> **not** verify that the current user created the movie. Any authenticated user
> can edit or delete any movie. This is a known limitation.

---

## Use Case Diagrams

### Anonymous visitor

```mermaid
graph TD
    AV([Anonymous Visitor])

    AV --> UC1[Browse all categories]
    AV --> UC2[Browse movies by category]
    AV --> UC3[View movie details]
    AV --> UC4[View movies as JSON]
    AV --> UC5[Log in via GitHub]
```

### Authenticated user

```mermaid
graph TD
    AU([Authenticated User])

    AU --> UC1[Browse all categories]
    AU --> UC2[Browse movies by category]
    AU --> UC3[View movie details]
    AU --> UC4[View movies as JSON]
    AU --> UC5[Add a movie]
    AU --> UC6[Edit a movie]
    AU --> UC7[Delete a movie]
    AU --> UC8[Log out]
```

---

## Sequence Diagrams

### GitHub OAuth login

```mermaid
sequenceDiagram
    actor User
    participant Browser
    participant Flask
    participant FlaskDance as Flask-Dance
    participant GitHub

    User->>Browser: Click "Github Log In"
    Browser->>Flask: GET /login/github
    Flask->>FlaskDance: make_github_blueprint redirect
    FlaskDance->>GitHub: Authorization request
    GitHub-->>Browser: GitHub login / consent page
    User->>GitHub: Approve
    GitHub-->>Flask: GET /login/github/authorized?code=...
    Flask->>FlaskDance: oauth_authorized signal fires github_logged_in()
    FlaskDance->>GitHub: POST /login/oauth/access_token
    GitHub-->>FlaskDance: access_token
    FlaskDance->>GitHub: GET /user
    GitHub-->>FlaskDance: github_info (id, login)
    FlaskDance->>Flask: Look up OAuth row by provider + github_user_id
    alt OAuth row exists
        Flask->>Flask: login_user(oauth.user)
    else New user
        Flask->>Flask: Create User + OAuth rows, db.session.commit()
        Flask->>Flask: login_user(new_user)
    end
    Flask-->>Browser: Flash "Successfully signed in", redirect /
```

### Browse movies (anonymous)

```mermaid
sequenceDiagram
    actor User
    participant Browser
    participant Flask
    participant SQLite

    User->>Browser: Open home page
    Browser->>Flask: GET /
    Flask->>SQLite: SELECT * FROM category ORDER BY name
    Flask->>SQLite: SELECT * FROM movie ORDER BY modify_dt DESC LIMIT 10
    SQLite-->>Flask: categories, recent_movies
    Flask-->>Browser: render index.html

    User->>Browser: Click a category link
    Browser->>Flask: GET /<category_id>
    Flask->>SQLite: SELECT * FROM category ORDER BY name
    Flask->>SQLite: SELECT * FROM category WHERE category_idnt=<id>
    Flask->>SQLite: SELECT * FROM movie WHERE category_idnt=<id> ORDER BY title DESC
    SQLite-->>Flask: categories, selected_category, movies
    Flask-->>Browser: render index.html

    User->>Browser: Click a movie title
    Browser->>Flask: GET /view/<movie_id>
    Flask->>SQLite: SELECT * FROM movie WHERE movie_idnt=<id>
    SQLite-->>Flask: movie (with joined user + category)
    Flask-->>Browser: render item_view.html
```

### Add a movie

```mermaid
sequenceDiagram
    actor User
    participant Browser
    participant Flask
    participant SQLite

    User->>Browser: Click "Add Movie"
    Browser->>Flask: GET /add
    Flask->>Flask: @login_required — user is authenticated
    Flask->>SQLite: SELECT * FROM category ORDER BY name
    SQLite-->>Flask: categories
    Flask-->>Browser: render item_edit.html (blank form)

    User->>Browser: Fill form and click Submit
    Browser->>Flask: POST /add (title, dd_category, desc, poster_img_url, trailer_url)
    Flask->>Flask: fill_movie(form, Movie())
    Flask->>Flask: movie.create_dt = now(), movie.user = current_user
    Flask->>SQLite: INSERT INTO movie ...
    SQLite-->>Flask: OK
    Flask-->>Browser: flash "<title> added", redirect /
```

### Edit a movie

```mermaid
sequenceDiagram
    actor User
    participant Browser
    participant Flask
    participant SQLite

    User->>Browser: Click "Edit" on a movie
    Browser->>Flask: GET /edit/<movie_id>
    Flask->>Flask: @login_required check
    Flask->>SQLite: SELECT * FROM category ORDER BY name
    Flask->>SQLite: SELECT * FROM movie WHERE movie_idnt=<id>
    SQLite-->>Flask: categories, movie
    Flask-->>Browser: render item_edit.html (pre-filled form, display_audit=true)

    User->>Browser: Modify fields and click Submit
    Browser->>Flask: POST /edit/<movie_id>
    Flask->>SQLite: SELECT * FROM movie WHERE movie_idnt=<id>
    Flask->>Flask: fill_movie(form, movie) sets modify_dt=now()
    Flask->>SQLite: UPDATE movie SET ...
    SQLite-->>Flask: OK
    Flask-->>Browser: flash "<title> updated", redirect /
```

### Delete a movie

```mermaid
sequenceDiagram
    actor User
    participant Browser
    participant Flask
    participant SQLite

    User->>Browser: Click "Delete" on a movie
    Browser->>Flask: GET /delete/<movie_id>
    Flask->>Flask: @login_required check
    Flask->>SQLite: SELECT * FROM movie WHERE movie_idnt=<id>
    SQLite-->>Flask: movie
    Flask-->>Browser: render item_delete.html (confirmation page)

    User->>Browser: Click "Delete" button
    Browser->>Flask: POST /delete/<movie_id>
    Flask->>SQLite: SELECT * FROM movie WHERE movie_idnt=<id>
    Flask->>SQLite: DELETE FROM movie WHERE movie_idnt=<id>
    SQLite-->>Flask: OK
    Flask-->>Browser: flash "<title> deleted", redirect /
```

---

## Authentication Flow

Flask-Dance and Flask-Login work together:

- **Flask-Dance** manages the GitHub OAuth 2.0 handshake and stores tokens in
  the `OAuth` table via `SQLAlchemyStorage`.
- **Flask-Login** manages the server-side session. `login_user()` / `logout_user()`
  set and clear the session cookie.
- `github_logged_in()` returns `False` explicitly to disable Flask-Dance's
  default token-saving behaviour (the app saves the token itself via the
  `SQLAlchemyStorage`).
- The `login_manager.login_view` is set to `'github.login'`, so visiting any
  `@login_required` route while unauthenticated redirects to the GitHub OAuth
  flow automatically.
- `current_user` is available in every Jinja2 template — it is either the
  logged-in `User` instance or an anonymous proxy. Templates test
  `current_user.is_authenticated` and `current_user.is_anonymous` to
  conditionally render the nav bar links and edit/delete controls.

---

## Template Architecture

All templates extend [`layout.html`](../templates/layout.html), which provides:

- A page title bar
- A nav bar that shows username + Logout (authenticated) or Login (anonymous)
  and conditionally shows the "Add Movie" link
- A flash message area (Bootstrap alert list)
- A `{% block content %}` slot
- A footer

| Template | Route(s) | Notes |
| --- | --- | --- |
| [`index.html`](../templates/index.html) | `/`, `/<category_id>` | Two-column layout: categories (left), movies (right). Edit/Delete links visible only to the movie's creator. |
| [`item_view.html`](../templates/item_view.html) | `/view/<movie_id>` | Shows poster image, trailer link, description, creator. Edit/Delete links visible only to the movie's creator. |
| [`item_edit.html`](../templates/item_edit.html) | `/add`, `/edit/<movie_id>` | Shared form for add and edit. `display_audit` template variable controls whether the read-only "Modified By" field is shown. |
| [`item_delete.html`](../templates/item_delete.html) | `/delete/<movie_id>` | Simple confirmation page with a POST form and a Cancel link. |

### Form field names

[`fill_movie()`](../application.py) reads these exact HTML `name` attributes.
Renaming them in any template will break the route:

| HTML field name | Maps to |
| --- | --- |
| `title` | `Movie.title` |
| `dd_category` | `Movie.category_idnt` |
| `desc` | `Movie.description` |
| `poster_img_url` | `Movie.poster_img_url` |
| `trailer_url` | `Movie.trailer_url` |

---

## Known Gotchas

These are non-obvious behaviours that have surprised contributors before.

1. **`User.id` must stay `id`** — Flask-Login's `UserMixin.get_id()` calls
   `self.id`. Renaming the column to anything else breaks session restoration.

2. **`.one()` raises on missing rows** — every route uses
   `Movie.query.filter_by(...).one()`. A bad ID in the URL raises
   `sqlalchemy.orm.exc.NoResultFound`, which Flask returns as an unhandled 500.
   There is no 404 handling yet.

3. **Timestamps are evaluated once at class definition** — `default=datetime.datetime.now()`
   in the `Category` and `Movie` class bodies runs when Python imports the
   module, not when a row is inserted. Use `default=datetime.datetime.now`
   (without the call parentheses) if you want per-row timestamps, or set the
   field explicitly in the route handler as `add_movie` already does for
   `create_dt`.

4. **No ownership check on edit/delete** — routes are `@login_required` but any
   authenticated user can edit or delete any movie. The template hides the
   links, but the routes are unprotected. A direct `POST /edit/<id>` bypasses
   the UI.

5. **Blueprint registers before `db.init_app()`** — the Flask-Dance blueprint
   must be registered on `app` before `db.init_app(app)` is called, or the
   OAuth token backend will not have a valid session.

6. **`client_secret.json` is read at import time** — the file is opened and
   parsed at module level. The application will crash on startup if the file is
   missing or malformed.

7. **`OAUTHLIB_INSECURE_TRANSPORT=1` required in development** — GitHub OAuth
   requires HTTPS. Without this environment variable, Flask-OAuthlib raises an
   `InsecureTransportError` on every login attempt.

---

## Local Development Setup

### Prerequisites

- Python 3.14
- `pipenv` (`pip install pipenv`)
- A GitHub OAuth App (see [GitHub docs](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/creating-an-oauth-app))

### 1. Clone and install dependencies

```bash
git clone https://github.com/aimeeu/movie-catalog.git
cd movie-catalog
pipenv install
```

### 2. Configure GitHub OAuth

Create a GitHub OAuth App:

- **Homepage URL:** `http://localhost:5000`
- **Authorization callback URL:** `http://localhost:5000/login/github/authorized`

Copy the client ID and secret into `client_secret.json`:

```json
{
  "github": {
    "client_id": "YOUR_CLIENT_ID",
    "client_secret": "YOUR_CLIENT_SECRET"
  }
}
```

### 3. Create the database and load seed data

```bash
pipenv run python application.py --setup
```

This runs `db.create_all()` and then calls [`movie_data.load_data()`](../movie_data.py),
which creates:

- One `admin` user (no OAuth row — cannot log in as admin)
- Seven categories: Action, Comedy, Drama, Fantasy, Horror, Kids, Science Fiction
- Eight seed movies spread across those categories

### 4. Run the application

```bash
export OAUTHLIB_INSECURE_TRANSPORT=1
pipenv run python application.py
```

Browse to `http://localhost:5000`.

### Adding a new category

Categories are created only by the seed script. There is no UI to add categories.
To add one, either:

- Add it to [`movie_data.py`](../movie_data.py) and re-run `--setup` (drops and
  recreates the database), or
- Insert a row directly: `INSERT INTO category (name, create_by) VALUES ('...', 1);`

### JSON endpoints

These endpoints require no authentication and are useful for debugging:

- `http://localhost:5000/movies/json` — all movies
- `http://localhost:5000/view/<movie_id>/json` — single movie

---

## Design Decisions

### Why Flask-Dance + Flask-Login together?

Flask-Dance handles the OAuth 2.0 handshake with GitHub and provides the token
management plumbing. Flask-Login manages the user session cookie independently
of the OAuth token. Using both means the app can log users in and out without
touching the OAuth token, and the session survives as long as the cookie is
valid regardless of token expiry.

### Why Flask-SQLAlchemy over raw SQLAlchemy?

The relationship between `Movie` and `Category` can be traversed as
`movie.category.name` without a second query, because Flask-SQLAlchemy
configures lazy-loading relationships automatically. This made the template code
simpler to write.

### Why SQLite?

Simplicity. The app is a learning project with a small, single-user dataset.
Migrating to PostgreSQL would require only changing `SQLALCHEMY_DATABASE_URI`.

### Add and Edit share a template

[`item_edit.html`](../templates/item_edit.html) is reused for both add and edit.
The route passes `form_title` ("Add Movie" or "Edit Movie") and `display_audit`
("false" or "true") to control what is rendered. This avoids duplicating the
form markup at the cost of a small conditional in the template.
