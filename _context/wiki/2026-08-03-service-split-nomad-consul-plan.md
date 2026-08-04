# Movie Catalog: service split + Nomad/Consul demo — plan and implementation log

Full approved plan: `~/.claude/plans/eager-popping-owl.md` (Claude Code plan file,
not in this repo). This note is the durable record — captures the decisions, the
bugs found during live deployment, and current status, for future sessions.

## Goal

Split the single-file Flask monolith (`application.py`, GitHub OAuth, SQLite) into
**frontend**, **backend**, **database** services, each its own Docker image, and
write four Nomad job spec variants demonstrating: (a) Nomad native service
discovery, (b) Consul service discovery, (c) Consul Connect service mesh with
explicit upstreams, (d) Consul Connect service mesh with transparent proxy.

## Decisions made (via Q&A with the user before implementation)

- **Database:** PostgreSQL, not SQLite — SQLite doesn't fit a multi-container/
  multi-node deployment.
- **Frontend:** Python Flask, server-rendered (reuses the existing Jinja templates),
  calling the backend's JSON API over HTTP — not a JS SPA. Keeps the whole project
  Python.
- **Auth:** GitHub OAuth/Flask-Dance dropped entirely. Backend owns username/password
  accounts, **seeded only — no public self-registration** (mirrors the old seeded
  "admin" user). Any logged-in seeded user may add/edit/delete any movie — no
  per-owner restriction. This is a deliberate simplification that also resolves a
  pre-existing bug: the old app's edit/delete routes were `@login_required` only and
  never actually checked the current user owned the record server-side (templates
  hid the buttons, but the routes didn't enforce it).
- **Deploy target:** the user's own already-running Multipass (Ubuntu 24.04) Nomad +
  Consul cluster, managed by a separate repo,
  `~/Dev/github/hashicorp-education/nomad-infrastructure` (Terraform + Ansible).
  Nomad v2.0.4 / Consul v2.0.2, TLS + ACLs enabled. Connect via
  `source nomad-infrastructure/ansible/set-cluster-env.sh` (reads server IP from that
  repo's `inventory.ini`, exports `NOMAD_ADDR`/`NOMAD_TOKEN`/`NOMAD_CACERT`/
  `CONSUL_HTTP_ADDR`/`CONSUL_HTTP_TOKEN`/`CONSUL_CACERT` from its bootstrap-token
  files) before any `nomad job run` / `consul config write`. This is a
  deploy-time-only dependency — movie-catalog's own repo carries no copy of those
  credentials.
  - Consul DNS domain on this cluster is `.global` (not the default `.consul`) —
    `consul_domain: "global"` in that repo's `ansible/group_vars/all.yaml`.
  - The user upgraded the cluster from service-discovery-only to workload identity +
    service mesh themselves (`playbooks/consul_nomad_workload_identity.yaml` then
    `playbooks/consul_nomad_service_mesh.yaml`) partway through this work — confirmed
    live: `consul acl auth-method list` shows `nomad-workloads` (JWT auth method),
    and `nomad node status -verbose` on the clients shows `consul.connect = true`
    plus `plugins.cni.version.consul-cni = v1.6.2`.
  - This resolved an early wrong assumption on my part: I initially thought Connect
    mesh patterns (c)/(d) would be undeployable from this Mac because `-dev-connect`
    is Linux-only — true for a bare local dev-mode agent, but irrelevant here since
    the actual cluster nodes are real Ubuntu Multipass VMs, not the Mac itself. Nomad
    CLI on macOS talking to a remote Linux cluster over HTTPS has no such limitation.
- **Job spec HCL patterns:** taken directly from the user's own live-verified
  reference jobs in `nomad-infrastructure/nomad-jobs/{nomad-sd,consul-sd,consul-mesh}/
  countdash-*.nomad.hcl` and the `devmode-macos/nomad.md`/`consul.md` guides in that
  repo (source-code-verified against `hashicorp/nomad` and `hashicorp/consul`), not
  generic web-sourced docs.
- **Build order:** dev + unit tests first (no cluster dependency), then integration
  against the real cluster, one commit per phase, **pause for review after each
  Nomad job deployment** rather than running straight through all four.

## Architecture

```
movie-catalog/
├── backend/movie_catalog_backend/   # Flask app factory, REST API
│   ├── models.py                    # User (id/username/password_hash), Category, Movie
│   ├── auth.py                      # werkzeug password hashing + itsdangerous bearer tokens
│   ├── decorators.py                # @token_required
│   ├── blueprints/{health,auth,categories,movies}.py
│   ├── seed_data.py, cli.py         # `flask seed-db` replaces the old --setup hack
├── frontend/movie_catalog_frontend/ # Flask app factory, server-rendered
│   ├── api_client.py                # BackendClient — thin requests wrapper
│   ├── blueprints/{health,auth,catalog}.py
│   ├── templates/, static/          # carried over from the monolith, url_for updated
├── database/Dockerfile              # FROM postgres:16-alpine + healthcheck only
├── deploy/nomad/
│   ├── 01-nomad-native-discovery.nomad.hcl
│   ├── 02-consul-discovery.nomad.hcl
│   ├── 03-consul-connect-upstreams.nomad.hcl
│   ├── 04-consul-connect-transparent-proxy.nomad.hcl   (not yet written)
│   ├── service-defaults/{database,backend,frontend}.hcl
│   └── intentions/{database,backend}.hcl
└── docker-compose.yml                # local E2E baseline
```

Backend REST surface: `GET /healthz`, `POST /api/auth/login`, `GET /api/categories`,
`GET /api/movies[?category_id=][&limit=]`, `GET /api/movies/<id>`,
`POST|PUT|DELETE /api/movies[/<id>]` (auth via `Authorization: Bearer <token>`).
Frontend holds the token in its own signed session cookie and forwards it — never
decodes it itself. A backend 401 clears the frontend session and redirects to
`/login`.

The one config value that changes across every deployment target (Compose vs. each
Nomad variant) is `BACKEND_API_URL` on the frontend (and `DATABASE_URL` on the
backend) — application code is byte-identical everywhere; only how that URL gets
injected differs.

## Real bugs found via live deployment (not caught by unit tests or `nomad job
validate` — only surfaced once actually running on the cluster)

1. **SQLite in-memory test teardown hang.** The Postgres integration test fixture's
   `db.drop_all()` after `yield` hung indefinitely — `DROP TABLE` blocked on a lock
   from the last test request's still-open read transaction. Fix: `db.session.remove()`
   before `db.drop_all()` in fixture teardown. (Backend `tests/test_postgres_integration.py`.)
2. **Docker port-publish vs. Nomad CNI bridge networking collision.** Declaring
   `ports = ["http"]` in a Docker task's `config` block while `network.mode = "bridge"`
   made the frontend container fail to start (`Address already in use` on its own
   listen port) — Docker's own port-publish mechanism and Nomad's CNI-managed bridge
   networking both tried to manage the same port. Fix: drop `ports = [...]` from the
   docker config entirely when using bridge mode; the `network.port` block alone
   (with `static`/`to`) is what Nomad's CNI plugin needs.
3. **Envoy upstream `local_bind_port` colliding with the app's own port.** In the
   explicit-upstreams mesh job, frontend's upstream to backend was configured with
   `local_bind_port = 5000` — the same port frontend's own Flask app listens on.
   Envoy's upstream listener and the app both bind inside the *same shared* bridge
   network namespace (one per task group), so this collided identically to bug #2
   but for a different reason. Fix: `local_bind_port = 5001` for that upstream (any
   value distinct from the consuming service's own listen port works — this is why
   the reference Countdash app deliberately uses different port numbers per service,
   9001 vs 9002, rather than reusing one port everywhere the way this app's services
   all default to 5000).
4. **TCP checks are rejected outright on Connect-enabled services.** `nomad job
   validate` errors with "tcp checks are not valid for Connect enabled services" —
   not just an `expose` nuance. Fix: dropped the health check entirely on the
   database service in the mesh job spec (Postgres has no HTTP endpoint to check
   instead).
5. **`nomad alloc restart` on an in-place-updated task still ran old code — until
   confirmed otherwise.** After editing (a)/(b) to add explicit `address` fields and
   rebuilding the backend image with the same `:v1` tag, `nomad job run` did an
   in-place update (same alloc IDs, no new allocation) rather than recreating the
   task. Re-running `flask seed-db --drop` inside it printed no generated-password
   line — the container was still running the *old* image content. Confirmed
   `nomad alloc restart <alloc> backend` does force the Docker driver to recreate
   the container from the current local image tag (verified live: the password line
   appeared after restart) — worth knowing since it's not obvious from the command's
   name whether it recreates or just restarts the process in place.

## Post-review follow-ups (after the user reviewed the note above)

- **Random admin password at seed time** (commit `6b35dbf`). `flask seed-db` no
  longer defaults to the hardcoded `admin123` — it generates one via
  `secrets.token_urlsafe(12)` and prints it once (`SEED_ADMIN_PASSWORD` env var
  still available for deterministic seeding, e.g. CI/docker-compose). Patterns (a)
  and (b) were re-seeded with `--drop` after this change; their current live admin
  passwords are `iJqXwHJkr5N2Jxjp` and `D3Cbn6a9E5Ly9mKj` respectively (username
  `admin` in both cases) — these are only useful for as long as those specific
  cluster allocations stay up; re-seeding generates new ones. Pattern (c) is still
  running on data seeded before this change (`admin`/`admin123`) since its job spec
  wasn't touched this round.
- **Explicit `service.address` fields for cloud portability** (commit `df35209`).
  Patterns (a) and (b) previously relied on Nomad's implicit default address
  detection, which happened to work on Multipass (resolves to the directly-routable
  bridged IP) but isn't guaranteed portable to a real cloud cluster — on AWS the
  default is normally the instance's private VPC IP, fine for internal
  service-to-service traffic but not reachable by an external browser. Fixed by
  pinning `address = attr.unique.network.ip-address` explicitly on every service
  (matches the reference repo's countdash convention), plus a `deployment_platform`
  variable + ternary on the frontend service specifically
  (`var.deployment_platform == "aws" ? attr.unique.platform.aws.public-hostname :
  attr.unique.network.ip-address`) so it registers the AWS public hostname when
  that var is set to `"aws"`. Not applied to (c)/(d): the reference repo's own
  bridge-mode mesh service blocks don't set `address` either — the sidecar's
  bridge-netns addressing handles that differently.

## Real issue found: Consul-registered mesh variants can't safely run concurrently

Patterns (b), (c), and (d) all register their services under **the same names**
(`movie-catalog-database`, `movie-catalog-backend`, `movie-catalog-frontend`) with
`provider = "consul"`. Consul's catalog is keyed by service name, not by job ID, so:

- (a) is isolated — it uses `provider = "nomad"`, a completely separate registry.
- (b)'s database/backend have no `connect{}` block, so they're not eligible as mesh
  upstream endpoints — Envoy's Connect-aware discovery only considers Connect-enabled
  instances of a destination name. (b) can safely run alongside (c)/(d).
- **(c) and (d) collide.** Both register Connect-enabled instances of the same
  service names. Running both simultaneously, Envoy load-balances a caller's
  upstream traffic across *every* healthy Connect-enabled instance of that name —
  across both jobs. Confirmed live: with (c) still running, seeding (d)'s freshly
  deployed database failed with "admin already exists" — (d)'s backend had been
  transparently routed to (c)'s already-seeded Postgres instance instead of its own.

**Practical implication:** only run one of (c)/(d) at a time. `nomad job stop
movie-catalog-mesh-upstreams` before `nomad job run
04-consul-connect-transparent-proxy.nomad.hcl` (or vice versa). (a) and (b) can stay
up throughout. A real fix for true concurrent operation would need per-variant
service names (and matching per-variant service-defaults/intentions/DNS
references) — not done here since the reference repo's own countdash job specs
follow the identical shared-naming convention across their nomad-sd/consul-sd/
consul-mesh variants, so this appears to be an accepted tradeoff in that
convention, not a movie-catalog-specific oversight.

## Status as of this note (Phases 1-9 done, Phase 10 remaining)

All commits on branch `refactor`. Currently live on the real cluster:

| Pattern | Job ID | Frontend URL | Status | Commit |
|---|---|---|---|---|
| (a) Nomad native discovery | `movie-catalog-nomad-sd` | `http://192.168.252.136:8080` | running | `c3fb65c`, `df35209` |
| (b) Consul discovery | `movie-catalog-consul-sd` | `http://192.168.252.132:8081` | running | `850831e`, `df35209` |
| (c) Consul Connect, explicit upstreams | `movie-catalog-mesh-upstreams` | `http://192.168.252.136:8082` | **stopped** (see collision note above) | `db46aa2` |
| (d) Consul Connect, transparent proxy | `movie-catalog-mesh-tproxy` | `http://192.168.252.132:8083` | running | `bd05097` |

(IPs are the Multipass client nodes the allocations landed on — Nomad may reschedule
across `nomad-consul-local-client-1/2` and `nomad-consul-local-ingress-client-1` on a
future `nomad job run`; re-check with `nomad service info movie-catalog-frontend` or
`nomad job status <job-id>` if a URL above stops responding. To bring (c) back:
`nomad job run deploy/nomad/03-consul-connect-upstreams.nomad.hcl`, then
`nomad job stop movie-catalog-mesh-tproxy` first if you want a clean, unambiguous
re-seed rather than cross-talk between the two.)

Current live admin credentials (username `admin` in all cases, regenerated each time
a database gets `--drop` re-seeded — these are only valid for the specific
allocations noted, not durable):

| Pattern | Password |
|---|---|
| (a) | `iJqXwHJkr5N2Jxjp` |
| (b) | `D3Cbn6a9E5Ly9mKj` |
| (c) | `admin123` (seeded before the random-password change; stopped, not currently reachable) |
| (d) | `E-OOVfP6jNiRw7JK` |

Each variant was verified with the **actual full golden path** (not just health
checks): browse the home page, log in, add a movie, confirm it persisted through to
Postgres and back out through the frontend. Pattern (d) additionally confirmed via
`nomad alloc exec ... getent hosts` that `movie-catalog-backend.virtual.global`
resolves to a `240.0.0.0/8` Consul virtual IP (intercepted by `consul-cni`) while the
classic `movie-catalog-backend.service.dc1.global` name resolves straight to the
real node IP, bypassing the mesh — matching the reference repo's own finding.

Backend: 25 tests (24 fast SQLite-tier + 1 thin Postgres-integration tier). Frontend:
27 tests (requests-mock against `BackendClient`, no live backend needed).

Images are tagged `:v1` (never `:latest` — matches the reference guide's own
"local-only images fail to pull" gotcha) and loaded via `docker save` +
`multipass transfer` + `docker load` onto all three Multipass clients (backend,
frontend); `database` is built in-place on each client from the tiny Dockerfile
(its base layer, `postgres:16-alpine`, is a public image each VM pulls directly
rather than shipping 113MB through multipass transfer). The backend image was
rebuilt and reloaded once mid-way through (for the random-password change) —
`nomad alloc restart <alloc> <task>` confirmed live to actually recreate the
container from the current local image tag, not just restart the process in place.

## Remaining work

- **Phase 10**: delete root `application.py`, `movie_data.py`, root `Pipfile`/
  `requirements.txt`, root `templates/`/`static/`; rewrite `AGENTS.md` and
  `docs/design.md` for the new architecture.
