# Dependency Modernization — 2026-08-03

Updated the application (originally built in 2018 on Python 3.6 / Flask 1.0.2)
to current dependency versions.

## Version changes

| Package | Before | After |
| --- | --- | --- |
| Python | 3.6 | 3.14 |
| Flask | 1.0.2 | 3.1.3 |
| Flask-SQLAlchemy | 2.3.2 | 3.1.1 |
| SQLAlchemy | 1.2.14 | 2.0.51 |
| Flask-Login | 0.4.1 | 0.6.3 |
| Flask-Dance | 1.1.0 | 7.1.0 |
| SQLAlchemy-Utils | 0.33.6 | 0.42.1 |
| requests / blinker / Werkzeug / Jinja2 | 2018-era | latest |

## Code changes

`application.py` — Flask-Dance 7.x renamed its token-storage module and class:

- `flask_dance.consumer.backend.sqla.SQLAlchemyBackend` →
  `flask_dance.consumer.storage.sqla.SQLAlchemyStorage`
- `blueprint.backend = SQLAlchemyBackend(...)` →
  `blueprint.storage = SQLAlchemyStorage(...)`

No other code changes were needed. Flask-SQLAlchemy 3.x model declarations,
the SQLAlchemy 2.0 query API (`Model.query`, `.one()`, `.filter_by()`), and
`sqlalchemy.orm.exc.NoResultFound` all still work as-is under the new
versions.

`Pipfile` / `Pipfile.lock` / `requirements.txt` — regenerated via
`pipenv lock` / `pipenv requirements` against Python 3.14.

`README.md` / `docs/design.md` — updated stated Python version and
`SQLAlchemyBackend` → `SQLAlchemyStorage` references to match.

## Verification

Ran the app end-to-end against the new dependency set (real `pipenv`
environment, not just import checks):

- `python application.py --setup` — created tables and seeded data
  successfully
- Started the dev server and curled: `/`, `/movies/json`, `/view/1`,
  `/view/1/json`, `/1` (category filter) — all `200`
- Curled `/add`, `/edit/1`, `/delete/1` unauthenticated — all `302`
  (correctly redirect to GitHub login)

## Not addressed

Left the known bugs documented in `AGENTS.md` untouched, since they're
pre-existing behavior issues, not upgrade blockers:

- `create_dt` / `modify_dt` defaults use `datetime.datetime.now()` evaluated
  once at class definition rather than per-row
- Edit/delete routes don't verify the current user owns the movie being
  modified
