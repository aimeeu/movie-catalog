# Movie Catalog Architecture and Design

A movie catalog split into three independently deployable services — **frontend**,
**backend**, **database** — used both as a working app and as a demo vehicle for
HashiCorp Nomad/Consul networking patterns.

## Table of Contents

- [Tech Stack](#tech-stack)
- [Architecture](#architecture)
- [Project Structure](#project-structure)
- [Data Model](#data-model)
- [Backend REST API](#backend-rest-api)
- [Frontend Routes](#frontend-routes)
- [Authentication Flow](#authentication-flow)
- [Sequence Diagrams](#sequence-diagrams)
- [Known Gotchas](#known-gotchas)
- [Local Development Setup](#local-development-setup)
- [Building Docker Images](#building-docker-images)
- [Nomad/Consul Deployment](#nomadconsul-deployment)

---

## Tech Stack

| Layer | Technology |
| --- | --- |
| Language | Python 3.14 |
| Backend web framework | Flask, Flask-SQLAlchemy |
| Frontend web framework | Flask, Jinja2 templates, `requests` |
| Database | PostgreSQL 16 |
| Auth | Backend-issued bearer tokens (`itsdangerous`), `werkzeug` password hashing |
| Frontend | Bootstrap 5.3 + Jinja2 templates |
| Dependency manager | pipenv (one `Pipfile` per service) |
| Containers | Docker (one image per service) |
| Orchestration (demo) | HashiCorp Nomad + Consul |

---

## Architecture

```mermaid
flowchart LR
    Browser -->|HTTP| Frontend[frontend\nserver-rendered UI]
    Frontend -->|"HTTP JSON\n(BACKEND_API_URL)"| Backend[backend\nREST API]
    Backend -->|"SQL\n(DATABASE_URL)"| Database[(database\nPostgreSQL)]
```

The frontend never talks to the database — it only ever calls the backend's JSON
API. The backend never renders HTML — it's JSON-only, plus `/healthz`. This means
the same two Docker images (`movie-catalog-frontend`, `movie-catalog-backend`) work
unmodified across every deployment target; only `BACKEND_API_URL` (frontend) and
`DATABASE_URL` (backend) change per environment — Compose sets them via
service-name DNS, each Nomad job spec variant sets them via a different
discovery/mesh mechanism (see [Nomad/Consul Deployment](#nomadconsul-deployment)).

---

## Project Structure

```text
movie-catalog/
├── backend/
│   ├── movie_catalog_backend/
│   │   ├── __init__.py          # create_app() factory
│   │   ├── config.py            # Config / DevelopmentConfig / TestingConfig / ProductionConfig
│   │   ├── extensions.py        # db = SQLAlchemy()
│   │   ├── models.py            # User, Category, Movie
│   │   ├── auth.py              # password hashing, bearer-token issue/verify
│   │   ├── decorators.py        # @token_required
│   │   ├── seed_data.py         # seed rows (admin user, categories, movies)
│   │   ├── cli.py               # `flask seed-db` command
│   │   └── blueprints/          # health, auth, categories, movies
│   ├── tests/
│   ├── wsgi.py
│   ├── Pipfile
│   └── Dockerfile
├── frontend/
│   ├── movie_catalog_frontend/
│   │   ├── __init__.py
│   │   ├── config.py
│   │   ├── api_client.py        # BackendClient — requests wrapper around the backend API
│   │   ├── decorators.py        # @login_required
│   │   ├── blueprints/          # health, auth, catalog
│   │   ├── templates/
│   │   └── static/
│   ├── tests/
│   ├── wsgi.py
│   ├── Pipfile
│   └── Dockerfile
├── database/
│   └── Dockerfile                # FROM postgres:16-alpine, healthcheck only
├── deploy/nomad/
│   ├── 01-nomad-native-discovery.nomad.hcl
│   ├── 02-consul-discovery.nomad.hcl
│   ├── 03-consul-connect-upstreams.nomad.hcl
│   ├── 04-consul-connect-transparent-proxy.nomad.hcl
│   ├── service-defaults/         # Consul protocol declarations (mesh variants)
│   ├── intentions/               # Consul allow-list (mesh variants)
│   ├── volumes/                  # dynamic host volume spec (database persistence)
│   ├── README.md
│   └── JOB-SPEC-GUIDE.md         # block-by-block explanation of the job specs
└── docker-compose.yml             # local full-stack dev/verification
```

---

## Data Model

Owned entirely by the backend (`backend/movie_catalog_backend/models.py`):

```mermaid
erDiagram
    USER ||--o{ CATEGORY : creates
    USER ||--o{ MOVIE : creates
    CATEGORY ||--o{ MOVIE : contains

    USER {
        int id PK
        string username
        string password_hash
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
```

Primary key naming (`User.id` vs `Category.category_idnt` vs `Movie.movie_idnt`) is
inconsistent — carried over unchanged from the original single-file app. Cosmetic,
not worth the churn of renaming.

---

## Backend REST API

All routes under `backend/movie_catalog_backend/blueprints/`. Write routes require
`Authorization: Bearer <token>` (see [Authentication Flow](#authentication-flow)).

| Method | Path | Auth | Notes |
| --- | --- | --- | --- |
| GET | `/healthz` | No | Runs `SELECT 1`; Consul/Nomad health check target |
| POST | `/api/auth/login` | No | `{username, password}` → `{token, expires_in, user}` |
| GET | `/api/categories` | No | All categories |
| GET | `/api/movies` | No | All movies, sorted by `modify_dt` desc. `?category_id=`, `?limit=` |
| GET | `/api/movies/<id>` | No | 404 if missing |
| POST | `/api/movies` | Yes | Create |
| PUT | `/api/movies/<id>` | Yes | Update |
| DELETE | `/api/movies/<id>` | Yes | Delete, `204` on success |

---

## Frontend Routes

All routes under `frontend/movie_catalog_frontend/blueprints/`, calling the backend
via `BackendClient`.

| Route | Notes |
| --- | --- |
| `GET /`, `GET /<category_id>` | Browse; recent-10 on `/`, filtered on `/<id>` |
| `GET /view/<movie_id>`, `GET /view/<movie_id>/json` | Movie detail |
| `GET /movies/json` | All movies as JSON |
| `GET /login`, `POST /login` | Calls `BackendClient.login()`, stores the token in the session |
| `GET /logout` | Clears the session |
| `GET /add`, `POST /add` (login required) | Create |
| `GET /edit/<id>`, `POST /edit/<id>` (login required) | Update |
| `GET /delete/<id>`, `POST /delete/<id>` (login required) | Confirm + delete |
| `GET /healthz` | Static `200 {"status": "ok"}` |

---

## Authentication Flow

No GitHub OAuth, no Flask-Login — the backend owns a small, **seeded-only** set of
username/password accounts (no public self-registration).

1. Frontend `POST /login` calls `BackendClient.login(username, password)`.
2. Backend checks the password hash (`werkzeug.security.check_password_hash`) and,
   on success, issues a signed, time-limited bearer token
   (`itsdangerous.URLSafeTimedSerializer`, default 1 hour).
3. Frontend stores `{token, username}` in its own signed session cookie. It never
   decodes the token — it's an opaque string the frontend stores and forwards.
4. On every write request, the frontend sends `Authorization: Bearer <token>`. The
   backend's `@token_required` decorator verifies the signature and expiry, then
   looks up the user.
5. A `401` from the backend (expired/invalid token) clears the frontend's session
   and redirects to `/login`.

**No per-owner ownership check**: any authenticated user may edit/delete any movie.
Deliberate — with only seeded/trusted accounts (not open signup), per-record
ownership isn't meaningful. This also resolves a bug in the original app, where
edit/delete routes were `@login_required` only and never actually verified the
current user owned the record server-side (the old UI just hid the buttons).

---

## Sequence Diagrams

### Login

```mermaid
sequenceDiagram
    participant Browser
    participant Frontend
    participant Backend
    participant Postgres

    Browser->>Frontend: POST /login (username, password)
    Frontend->>Backend: POST /api/auth/login
    Backend->>Postgres: SELECT user WHERE username=?
    Postgres-->>Backend: user row
    Backend-->>Frontend: 200 {token, user}
    Frontend->>Frontend: session["auth_token"] = token
    Frontend-->>Browser: 302 redirect to /
```

### Add movie

```mermaid
sequenceDiagram
    participant Browser
    participant Frontend
    participant Backend
    participant Postgres

    Browser->>Frontend: POST /add (form data)
    Frontend->>Backend: POST /api/movies (Authorization: Bearer token)
    Backend->>Backend: verify token
    Backend->>Postgres: INSERT movie
    Postgres-->>Backend: OK
    Backend-->>Frontend: 201 {movie}
    Frontend-->>Browser: 302 redirect to / (flash "<title> added")
```

---

## Known Gotchas

- `create_dt`/`modify_dt` defaults are `default=lambda: datetime.now(timezone.utc)`
  — a callable, evaluated per row. The original app used
  `default=datetime.datetime.now()`, evaluated once at class-definition time (a
  real bug: every row got the same timestamp). Don't regress this.
- `Movie.category_idnt`, `Category.category_idnt`, `User.id` naming inconsistency
  is intentional debt, not accidental — see [Data Model](#data-model).
- Backend's `/healthz` does a real `SELECT 1`, so it fails (correctly) if Postgres
  isn't reachable — don't simplify it to a static `200`.
- The database Docker image has no init SQL — schema and seed data are owned by
  the backend (`flask seed-db`), not baked into the image. All four Nomad job
  specs' `database` groups mount a dynamic host volume at
  `/var/lib/postgresql/data`, so data *does* survive `nomad job stop`/
  reschedule now — see
  [`deploy/nomad/JOB-SPEC-GUIDE.md`](../deploy/nomad/JOB-SPEC-GUIDE.md#the-volume-block).
- `flask seed-db` is idempotent — `load_data()` in `seed_data.py` skips
  seeding if an `admin` user already exists, rather than crashing on a
  duplicate-username insert. This is what lets every Nomad job spec's
  `backend` group run it automatically via a `poststart` `seed` task on
  *every* deploy (see
  [`deploy/nomad/JOB-SPEC-GUIDE.md`](../deploy/nomad/JOB-SPEC-GUIDE.md#the-lifecycle-block))
  rather than needing a manual step each time — don't regress the guard back
  to an unconditional insert.
- `flask seed-db` generates a random admin password by default and prints it once
  — capture it from the command output (docker-compose/local), or from the
  `seed` task's logs (`nomad alloc logs -task seed <alloc-id>`) in a Nomad
  deployment. Set `SEED_ADMIN_PASSWORD` for a deterministic password instead
  (e.g. CI, docker-compose).

---

## Local Development Setup

### Prerequisites

- Python 3.14
- [pipenv](https://pipenv.pypa.io/)
- Docker + Docker Compose (for the full-stack path)

### Full stack (recommended)

```bash
docker compose up --build
docker compose exec backend flask --app movie_catalog_backend seed-db
```

Open <http://localhost:8080>.

### Individual services

Refer to the root [README.md](../README.md#running-services-individually).

---

## Building Docker Images

`backend`, `frontend`, and `database` each build to a single-platform image by
default — `docker build` (or `docker compose build`) produces an image for
whatever architecture the Docker daemon you're running on uses. That's enough
for local development and for a Nomad cluster where every client shares your
dev machine's architecture.

You need a multi-architecture (or explicitly cross-architecture) build in two
situations: your Nomad clients don't all share one CPU architecture (e.g. an
arm64 Multipass VM on an Apple Silicon Mac alongside an amd64 cloud instance),
or you're building on one architecture and deploying to clients that only run
the other (e.g. building on an amd64 CI runner for arm64 clients).

Both base images this project builds on already publish official multi-arch
manifests (`python:3.14-slim`, `postgres:16-alpine` — both cover `linux/amd64`
and `linux/arm64/v8`), so nothing in the Dockerfiles themselves needs to change;
only the build *command* does.

### One-time setup: enable cross-platform builds

Building for an architecture other than the one Docker is currently running on
needs QEMU emulation registered, plus a builder that supports multiple
platforms. Docker Desktop (macOS/Windows) ships with both already; on Linux,
set them up once:

```bash
docker run --privileged --rm tonistiigi/binfmt --install all
docker buildx create --name movie-catalog-builder --use
docker buildx inspect --bootstrap
```

### Building for one specific architecture

Use `--platform` with `docker buildx build` and `--load` to build for a single
target architecture and load the result into your local Docker engine, exactly
as if you'd run a normal `docker build` on a machine of that architecture:

```bash
docker buildx build --platform linux/arm64 -t movie-catalog-backend:v1 --load backend/
docker buildx build --platform linux/amd64 -t movie-catalog-backend:v1 --load backend/
```

Repeat per service (`backend/`, `frontend/`, `database/`). `--load` only
supports one platform per invocation — Docker's local image store has no
concept of a multi-platform image, only a registry does (next section).

### Building both architectures under one tag (registry required)

If you want a single tag that resolves to the right architecture automatically
on every Nomad client — no per-client rebuild, no `docker save`/`docker load`
juggling — build both platforms in one invocation and `--push` the resulting
multi-platform manifest to a registry your Nomad clients can reach:

```bash
docker buildx build \
  --platform linux/amd64,linux/arm64 \
  -t <registry>/movie-catalog-backend:v1 \
  --push \
  backend/
```

Repeat for `frontend/`. `database/`'s Dockerfile is trivial (no `COPY` of app
code, just a `HEALTHCHECK` layered on `postgres:16-alpine`) — building it
natively and directly on each client, as [`deploy/nomad/README.md`](../deploy/nomad/README.md)
already suggests, is usually simpler than involving a registry for it at all.

Once a multi-platform manifest is pushed, `docker pull` (and Nomad's Docker
driver) automatically selects the slice matching each client's own
architecture from that same `:v1` tag — the per-client image-transfer steps in
[`deploy/nomad/README.md`](../deploy/nomad/README.md#prerequisites) only apply
if you're *not* using a shared registry.

---

## Nomad/Consul Deployment

`deploy/nomad/` contains four job spec variants deploying the same three Docker
images with different HashiCorp networking patterns:

| Variant | File | Demonstrates |
| --- | --- | --- |
| (a) | `01-nomad-native-discovery.nomad.hcl` | Nomad's own service registry — no Consul dependency |
| (b) | `02-consul-discovery.nomad.hcl` | Consul catalog + DNS — no service mesh |
| (c) | `03-consul-connect-upstreams.nomad.hcl` | Consul Connect service mesh, explicit `upstreams` |
| (d) | `04-consul-connect-transparent-proxy.nomad.hcl` | Consul Connect service mesh, `transparent_proxy` |

Refer to [`deploy/nomad/README.md`](../deploy/nomad/README.md) for prerequisites and
per-variant run/verify steps, including the constraint that (c) and (d) can't run
simultaneously (they register Connect-enabled services under the same Consul
service names). Refer to
[`deploy/nomad/JOB-SPEC-GUIDE.md`](../deploy/nomad/JOB-SPEC-GUIDE.md) for a
block-by-block explanation of every HCL section in the four job specs — useful
if you're editing one of them rather than just running it.
