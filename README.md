# Movie Catalog

A movie catalog web app — browse by category, view details, and (once logged in)
add, edit, and delete movies.

Originally a 2018 single-file Flask app (Udacity Full Stack Web Developer
Nanodegree, GitHub OAuth login, SQLite). It's since been modernized (current Python/
Flask/SQLAlchemy versions) and split into three independently deployable services —
**frontend**, **backend**, **database** — to demo HashiCorp Nomad and Consul
networking patterns. See [`docs/design.md`](docs/design.md) for the full
architecture and [`deploy/nomad/README.md`](deploy/nomad/README.md) for the Nomad/
Consul deployment guide.

## Architecture

```text
Browser --> frontend (Flask, server-rendered) --> backend (Flask, JSON API) --> database (Postgres)
```

- **`backend/`** — REST API, owns the Postgres database, issues bearer tokens on
  login. No UI.
- **`frontend/`** — server-rendered UI (Jinja templates), calls the backend over
  HTTP. Holds the logged-in user's session; never talks to the database directly.
- **`database/`** — a thin `postgres:16-alpine` image. Schema and seed data are
  owned by the backend (`flask seed-db`), not baked into this image.

Each has its own `Pipfile`, `Dockerfile`, and test suite.

## Quickstart (Docker Compose)

```bash
docker compose up --build
docker compose exec backend flask --app movie_catalog_backend seed-db
```

`flask seed-db` prints a generated admin password once — save it, it won't be shown
again. (Set `SEED_ADMIN_PASSWORD` before seeding if you want a fixed password
instead, e.g. for scripting.)

Open <http://localhost:8080>.

## Running services individually

```bash
# Backend
cd backend
pipenv install
DATABASE_URL=postgresql+psycopg://user:pass@localhost:5432/movie_catalog \
  SECRET_KEY=dev-backend-secret \
  pipenv run flask --app movie_catalog_backend seed-db
DATABASE_URL=postgresql+psycopg://user:pass@localhost:5432/movie_catalog \
  SECRET_KEY=dev-backend-secret \
  pipenv run gunicorn -b 0.0.0.0:5000 wsgi:app

# Frontend (in another terminal)
cd frontend
pipenv install
BACKEND_API_URL=http://localhost:5000 SECRET_KEY=dev-frontend-secret \
  pipenv run gunicorn -b 0.0.0.0:8080 wsgi:app
```

## Testing

```bash
# Backend — fast tier (in-memory SQLite), runs by default
cd backend && pipenv run pytest

# Backend — thin Postgres-integration tier, catches dialect-specific bugs
# the SQLite tier's looser typing would hide
TEST_DATABASE_URL=postgresql+psycopg://user:pass@localhost:5432/movie_catalog \
  pipenv run pytest -m postgres

# Frontend — mocks the backend API, no live backend needed
cd frontend && pipenv run pytest
```

## Deploying to Nomad + Consul

Four Nomad job spec variants under `deploy/nomad/` demo the same three services
wired together with different HashiCorp networking patterns: Nomad native service
discovery, Consul service discovery, Consul Connect service mesh (explicit
upstreams), and Consul Connect service mesh (transparent proxy). See
[`deploy/nomad/README.md`](deploy/nomad/README.md) for prerequisites and per-variant
run/verify steps, and
[`deploy/nomad/JOB-SPEC-GUIDE.md`](deploy/nomad/JOB-SPEC-GUIDE.md) for a
block-by-block explanation of the job specs themselves. Building images for a
Nomad cluster that mixes CPU architectures (arm64/amd64)? See
[Building Docker Images](docs/design.md#building-docker-images) in
`docs/design.md`.

## License

Apache-2.0 — see [LICENSE](LICENSE).
