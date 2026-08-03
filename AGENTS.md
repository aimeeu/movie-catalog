# AGENTS.md

This file provides guidance to agents when working with code in this repository.

## Commands

```bash
pipenv run python application.py --setup  # Create database + seed data
pipenv run python application.py           # Run app (requires OAUTHLIB_INSECURE_TRANSPORT=1)
```

## Non-Obvious Gotchas

**Database Models**
- User.id column name is hardcoded—flask_login.UserMixin requires it (cannot rename)
- Primary key naming is inconsistent: User.id vs Category.category_idnt vs Movie.movie_idnt
- Default timestamps (create_dt, modify_dt) use `default=datetime.datetime.now()` evaluated once at class definition, NOT per-row insert (lines 106, 108 in application.py)
- Foreign key references must use exact column name: `db.ForeignKey(Category.category_idnt)` NOT category_id

**Routes & Queries**
- Edit/delete routes skip user ownership verification—only @login_required, never check if current_user created the movie
- `.one()` used throughout; raises NoResultFound on missing ID (not silent failure like .first())
- Form field names hardcoded in fill_movie()—must match HTML form names exactly (e.g., `dd_category` for dropdown)

**OAuth & Secrets**
- client_secret.json loaded at app startup (not lazy)
- github_logged_in() returns False to prevent default token persistence (line 232)
- Blueprint must register BEFORE models are created or auth fails

**Testing**
- No automated tests exist; no testing framework installed
- If adding tests: use separate test DB (not catalog.db), mock GitHub OAuth routes, use pipenv install --dev pytest

**Environment**
- Requires `export OAUTHLIB_INSECURE_TRANSPORT=1` for dev (GitHub OAuth demands HTTPS)
- Python 3.6 only (specified in Pipfile)
