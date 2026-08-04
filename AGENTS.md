# AGENTS.md

This file provides guidance to agents when working with code in this repository.

## Architecture

Three independent services, each with its own Docker image — see `docs/design.md`
for the full picture:

- `backend/` — Flask JSON API (`movie_catalog_backend`), owns the Postgres database
- `frontend/` — Flask server-rendered UI (`movie_catalog_frontend`), calls the
  backend over HTTP via `BackendClient`
- `database/` — minimal `postgres:16-alpine` image (schema/seed data owned by the
  backend, not baked into this image)

## Commands

```bash
# Local dev, full stack:
docker compose up --build
docker compose exec backend flask --app movie_catalog_backend seed-db

# Backend, standalone:
cd backend && pipenv install && pipenv run pytest                       # fast tier (SQLite)
TEST_DATABASE_URL=postgresql+psycopg://... pipenv run pytest -m postgres # thin Postgres tier
pipenv run flask --app movie_catalog_backend seed-db [--drop]

# Frontend, standalone:
cd frontend && pipenv install && pipenv run pytest                      # requests-mock, no live backend needed
```

## Non-Obvious Gotchas

### Database Models (`backend/movie_catalog_backend/models.py`)

- Primary key naming is inconsistent: `User.id` vs `Category.category_idnt` vs
  `Movie.movie_idnt` — carried over from the original app, cosmetic, deliberately
  left as-is
- `create_dt`/`modify_dt` defaults are `default=lambda: datetime.now(timezone.utc)`
  (a callable) — do NOT change to `default=datetime.now(timezone.utc)` (a value
  evaluated once at class-definition time), that was a real bug in the original
  single-file app

### Auth (`backend/movie_catalog_backend/auth.py`, `decorators.py`)

- No GitHub OAuth, no Flask-Login. Backend issues its own signed, time-limited
  bearer token (`itsdangerous.URLSafeTimedSerializer`) on `POST /api/auth/login`;
  `@token_required` verifies it on write routes
- Frontend never decodes the token — it stores whatever the backend returned in its
  own session cookie and forwards it as `Authorization: Bearer <token>`. A 401 from
  the backend clears the frontend session and redirects to `/login`
- No per-owner ownership check on edit/delete — any authenticated (seeded) user can
  modify any movie. Deliberate: there's no public self-registration, only seeded
  accounts, so per-record ownership isn't meaningful here
- `flask seed-db` generates a random admin password via `secrets.token_urlsafe(12)`
  and prints it once, unless `SEED_ADMIN_PASSWORD` is set explicitly (e.g. for
  docker-compose/CI determinism)

### Routes

- Backend is JSON-only (`/api/...` + `/healthz`); frontend owns every
  human-facing route and calls the backend via `BackendClient`
  (`frontend/movie_catalog_frontend/api_client.py`)
- The one config value that changes across every deployment target is
  `BACKEND_API_URL` on the frontend (and `DATABASE_URL` on the backend) —
  application code is identical everywhere; only how that URL gets injected
  differs (Compose service-name DNS vs. each Nomad variant's discovery mechanism)

### Testing

- Backend has two tiers: fast (in-memory SQLite, default `pytest` run) and a thin
  Postgres-only tier (`pytest -m postgres`, requires `TEST_DATABASE_URL`) — the
  Postgres tier exists specifically to catch dialect divergence SQLite's looser
  typing would hide, not to duplicate the fast suite
- Postgres-tier fixture teardown must call `db.session.remove()` before
  `db.drop_all()`, or `DROP TABLE` hangs indefinitely on a lock from the last
  request's still-open transaction
- Frontend tests use `requests-mock` against `BackendClient` — no live backend
  required

### Nomad/Consul deployment (`deploy/nomad/`) — see `deploy/nomad/README.md`

- Four job spec variants demo Nomad native discovery, Consul discovery, Consul
  Connect (explicit upstreams), and Consul Connect (transparent proxy)
- Patterns (c) and (d) register Connect-enabled services under the *same* Consul
  service names — running both simultaneously makes Envoy load-balance across both
  jobs' instances. Stop one before running the other for a clean demo
- Docker images are always tagged with an explicit version (`:v1`, never `:latest`)
  — Nomad's Docker driver only skips a pull attempt for non-`:latest` tags already
  present locally
