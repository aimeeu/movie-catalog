# Movie Catalog: automatic database seeding via a `poststart` lifecycle task

Follow-up to `2026-08-04-database-persistence-host-volumes-plan.md` (dynamic host
volumes) and the live debugging session that followed it (image distribution,
then a `backend` cold-start crash fixed with an explicit `restart` block — see
`deploy/nomad/JOB-SPEC-GUIDE.md`'s "Field choices that look arbitrary but aren't").
Seeding (`flask seed-db`) was the last manual step left in the Nomad deploy flow;
this note covers making it automatic.

## Goal

Run `flask seed-db` as part of `nomad job run` itself, for all four job spec
variants, instead of a separate `nomad alloc exec ... flask ... seed-db` step
the operator has to remember and run by hand every time.

## Research: `lifecycle` block and task dependencies

Read both pages the user pointed to
(`nomad/docs/job-specification/lifecycle`,
`nomad/docs/job-declare/task-dependencies`) before designing anything:

- `hook = "prestart"` (blocks main tasks until done, unless `sidecar = true`),
  `"poststart"` (starts once every main task in the group is running),
  `"poststop"` (runs after main tasks stop/exhaust retries).
- `sidecar = false` → ephemeral, runs once to completion, not restarted after
  success. `sidecar = true` → long-lived, restarted if it dies while the alloc
  runs.
- **Lifecycle hooks only coordinate tasks within the same task group.** No
  mechanism exists to order a task in one group against a task in another.
  Confirmed explicitly in both docs pages — this ruled out the user's first
  framing of the question ("can we seed as part of the `database` task?")
  immediately, for two independent reasons:
  1. `database` and `backend` are separate groups; lifecycle can't reach
     across that boundary regardless of hook type.
  2. Seeding goes through the app's own SQLAlchemy models and the `flask`
     CLI, which only exist in the `movie-catalog-backend` image. `database`'s
     image is bare `postgres:16-alpine` — no Python, no app code, by design
     (see `docs/design.md`'s Project Structure section).

**Conclusion:** the only viable location is a second task in the `backend`
group, `hook = "poststart"`, `sidecar = false` — starts once `backend`'s main
task is running (the one real dependency `seed-db` has), runs to completion,
and doesn't restart after success.

## Blocker found before implementing: `flask seed-db` wasn't idempotent

A `poststart` task runs on **every** new allocation, not just the first
deploy — including every future restart/reschedule, which are now common
since [the dynamic host volume work] made the database persistent. Read
`backend/movie_catalog_backend/seed_data.py` before wiring anything in:

- `load_data()` unconditionally created a new `admin` `User`, 7 `Category`
  rows, and 8 `Movie` rows on every call — no "already seeded" check.
- `User.username` has `unique=True` (`models.py`).

Running this a second time against an already-seeded database (the normal
case after the first deploy) would hit a `db.session.commit()` `IntegrityError`
on the duplicate `"admin"` username and crash — meaning a naive `poststart`
wiring would crash-loop the `seed` task on every single future alloc, not just
work once and go quiet.

**Fix**, in `backend/movie_catalog_backend/seed_data.py`:

```python
def load_data():
    if User.query.filter_by(username="admin").first():
        return False, None

    admin, generated_password = _create_admin_user()
    categories = _create_categories(admin)
    _create_movies(admin, categories)
    db.session.commit()
    return True, generated_password
```

`cli.py`'s `seed_db` command updated for the new `(seeded, generated_password)`
return shape — prints `"Database already seeded - skipping"` on the no-op
path instead of the misleading `"Database seeded"`. Added
`test_seed_db_command_is_idempotent` (invoke `seed-db` twice, assert the
second run's output contains "already seeded", assert row counts didn't
double). Full backend suite: 25 passed, 1 skipped (the Postgres-integration
tier, no `TEST_DATABASE_URL` set locally) — run via a throwaway venv since
`pipenv` wasn't on `PATH` in this session
(`python3 -m venv /tmp/.../backend-venv && pip install flask flask-sqlalchemy
"psycopg[binary]" gunicorn pytest`).

## Implementation: the `seed` task

Added to the `backend` group in all four `deploy/nomad/*.nomad.hcl` files,
identically in shape (differs only in `env`/`template`, matching how
`backend`'s own DB connection info already differs per variant):

```hcl
task "seed" {
  driver = "docker"

  lifecycle {
    hook    = "poststart"
    sidecar = false
  }

  config {
    image   = "movie-catalog-backend:v1"
    command = "flask"
    args    = ["--app", "movie_catalog_backend", "seed-db"]
  }

  env { ... }        # duplicated from the `backend` task — no locals{} in
                      # Nomad HCL2 to share it; keep both in sync by hand
  restart {           # same shape as `backend`'s own restart block, and for
    attempts = 3      # the identical reason: poststart only guarantees
    delay    = "10s"  # `backend`'s main task is running, not that `database`
    interval = "2m"   # is actually reachable yet — same cold-start race,
    mode     = "delay" # one hop later. Nomad's default (2 attempts/30m/fail)
  }                    # gives up faster than a cold Postgres becomes healthy.

  resources {
    cpu    = 100
    memory = 128
  }
}
```

In bridge-mode variants (c)/(d), `seed` needs no `connect {}` of its own —
`connect` is declared once at the group's `service` level; every task in that
group (including `seed`) already shares the same bridge network namespace as
`backend`, so the same Envoy upstream/transparent-proxy redirect applies
automatically.

All four variants validate clean (`nomad job validate`).

## Local test hit a false negative — worth remembering for next time

Deployed variant (a) to the local single-node `nomad agent -dev` on this Mac
to verify live. The `seed` task crash-looped with
`sqlalchemy.exc.OperationalError: connection to server at "127.0.0.1", port
<N> failed: Connection refused` — looked like a real bug at first.

**Root cause: not a bug, a property of this specific local dev agent.**
`nomad node status -verbose` on it shows `unique.network.ip-address =
127.0.0.1`. Every service in this job (`database`, `backend`, `frontend`)
registers under `attr.unique.network.ip-address` — so on this agent, the
`nomadService` template `seed`/`backend` render resolves to `127.0.0.1:<db's
dynamic port>`. That address is reachable *from the host* (confirmed with
`nc -zv 127.0.0.1 <port>` — succeeded, and `nomad service info` /
`database`'s own TCP health check agreed it was "healthy") but **not from a
sibling Docker container** — each container has its own loopback interface,
and Docker Desktop's host-to-container port forwarding doesn't extend to
container-to-container traffic.

Confirmed this wasn't specific to the new `seed` task: `backend`'s own health
check (`Nomad Service Checks: ... healthiness failure`) was failing for the
identical reason, unrelated to anything just added. On the real
`nomad-infrastructure` Multipass cluster, `attr.unique.network.ip-address`
resolves to each VM's actual LAN IP (`192.168.252.x`, confirmed in the
previous session) — genuinely reachable container-to-container over the
VM's Docker bridge, which is exactly how `backend` got manually seeded
successfully earlier today. Stopped the crash-looping local job rather than
let it keep churning; did not attempt to "fix" this locally since it's a
property of the throwaway dev agent, not of the job spec.

**Takeaway for future sessions**: this local dev agent cannot validate
Nomad-service-discovery-dependent container-to-container traffic for this
job. Structural/`nomad job validate` checks and code review are the right
tools locally; live confirmation of cross-container connectivity needs the
real cluster.

## Operational gotcha found while answering a follow-up question

User asked how to find the generated admin password now that seeding is
automatic (it used to print to an interactive `nomad alloc exec` session the
operator was already watching). Answer, added to `README.md`'s "Seeding the
database" section:

```bash
nomad alloc logs -task seed "$BACKEND_ALLOC"
```

Two caveats worth keeping in mind (also now in `README.md`):

1. The password line only ever appears in the logs of the *one* `seed` run
   that actually seeded — every subsequent run just logs "already seeded".
2. Nomad garbage-collects a terminal allocation's logs after a while — if the
   operator doesn't capture it soon after first deploy, it's unrecoverable
   from Nomad's side.

Two recovery paths if it's already lost, documented with different
tradeoffs: `flask seed-db --drop` (destructive — wipes categories/movies
too), or `flask shell` + a short Python snippet using
`movie_catalog_backend.auth.hash_password` to reset just the `admin` row
without touching seed data (no code changes needed — `flask shell` is a
built-in Flask CLI command, works against any Flask app).

## Follow-up: a durable password via Nomad Variables

User asked directly: can the admin password be stored in a Nomad Variable
instead, either written before or after `seed` runs? Researched both
directions against the actual Nomad docs before answering (Variables
concepts page, the `nomadVar`/`nomadVarExists` template functions, `nomad
var put`, and workload-identity ACL policy attachment via `nomad acl policy
apply -job/-group/-task`) rather than guessing.

**"Before" (implemented) — pre-set the password, read it via a template.**
Every task automatically has read/list access, via its own workload
identity, to Nomad Variables at its own implicit path
(`nomad/jobs/$job_id/$task_group/$task_name`) — **no ACL policy setup
required**. Added a second `template` block to `seed` in all four job specs:

```hcl
template {
  data        = <<EOH
{{ if nomadVarExists "nomad/jobs/movie-catalog-nomad-sd/backend/seed" }}
{{ with nomadVar "nomad/jobs/movie-catalog-nomad-sd/backend/seed" }}
SEED_ADMIN_PASSWORD = "{{ .admin_password }}"
{{ end }}
{{ end }}
EOH
  destination = "local/seed-password-env.txt"
  env         = true
}
```

Two things worth flagging about this specific template:

- `nomadVar` **blocks the render until the path exists** if referenced
  directly on a path that isn't there — the docs explicitly recommend
  wrapping it in `nomadVarExists` to avoid that. Without the wrapper, `seed`
  would hang forever the moment an operator *hadn't* pre-set the variable,
  which would've been strictly worse than today's behavior.
- Path literal differs per variant (matching each file's own job ID) — not
  an inconsistency to reconcile, each variant is just addressing its own
  implicit path.
- Zero backend code changes: `seed_data.py`'s `_create_admin_user()` already
  reads `SEED_ADMIN_PASSWORD` from the environment when set (the existing
  deterministic-password path used for docker-compose/CI) — this just gives
  the Nomad deploy path a way to populate that same env var from a durable
  source instead of a one-time log line.

**Verified live** on the local dev agent (after rebuilding all three `:v1`
images, which had disappeared from local Docker's image cache at some point
during today's long session — unrelated churn, not a bug):

1. Deployed before creating the variable — `nomad alloc fs <alloc>
   seed/local/seed-password-env.txt` came back **empty**, confirming
   `nomadVarExists` correctly returned false and didn't block the render.
2. `nomad var put nomad/jobs/movie-catalog-nomad-sd/backend/seed
   admin_password=test-password-12345`.
3. Same file, re-checked without redeploying — now contained
   `SEED_ADMIN_PASSWORD = "test-password-12345"`. Confirms the template
   watches the variable and re-renders live, the same way the `nomadService`
   ones already do — no `nomad job run` needed to pick up a newly-set
   variable.
4. `seed` itself still couldn't complete on this agent — same pre-existing
   `127.0.0.1`-loopback container-to-container issue documented earlier in
   this note, unrelated to this specific change. Cleaned up: stopped the job,
   `nomad var purge`d the test variable.

**"After" (not implemented) — have `seed` generate and write the password
itself.** Explained to the user but deliberately not built: needs an
`identity { env = true }` block for a usable `NOMAD_TOKEN`, plus an
**explicit** ACL policy scoped to that exact job/group/task (the implicit
grant every task gets is read/list only, not write) applied out-of-band via
`nomad acl policy apply -job ... -group backend -task seed ...`, plus
something inside the container able to actually call Nomad's API (bundle the
`nomad` CLI into the backend image, or hit the API directly — Nomad has a
Task API mechanism for in-task self-service calls, but its exact
address/socket details weren't fully confirmed from the docs in this pass).
More privilege granted to a task, more moving parts, for comparatively
little benefit over the read-only direction above.

## Follow-up: getting images onto every client (`push-images.sh`)

Separate blocker hit while redeploying for real-cluster verification (below):
each Multipass client VM runs its own isolated Docker daemon, so a fresh
`docker build` on the dev machine doesn't make an image available to any
client — jobs failed with `pull access denied` since nothing pushes these
local-only images to a registry. Root-caused, then automated the existing
manual `docker save` / `multipass transfer` / `docker load` workaround (see
`README.md`'s "Getting images onto every Nomad client" section) into
`deploy/nomad/scripts/push-images.sh`, per explicit user request. Behavior,
per the user's own answers to clarifying questions:

- Always rebuilds all three images (backend, frontend, database) fresh, saves
  them to one tarball.
- Discovers client VMs via `multipass list --format csv`, filtering for any
  instance name containing `"client"` — matches this cluster's naming
  (`*-client-N`, `*-ingress-client-N`), excludes `*-server-N`. No arguments
  needed.
- Always transfers + loads onto every discovered, running client VM; a
  failure on one VM doesn't stop the others, and a summary (succeeded/
  skipped/failed) prints at the end.

Written to be portable across macOS's ancient system `/bin/bash` (3.2.57, no
`mapfile`/`readarray`) and modern Homebrew bash, since `#!/usr/bin/env bash`
isn't guaranteed to resolve to a modern bash on every Mac — verified
`bash -n` clean under both. Live-tested end-to-end against the real
Multipass cluster: built all three images, transferred and loaded onto all
three client VMs, confirmed present via `docker images` on each, confirmed
local tarball cleanup. `README.md`'s Option B now references it as the
one-command path, keeping the manual steps as the underlying explanation.

## Real-cluster verification (2026-08-04)

Deployed `01-nomad-native-discovery.nomad.hcl` fresh on the actual
`nomad-infrastructure`-provisioned Multipass cluster (after purging the prior
job and refreshing images with `push-images.sh` above) — automatic
`poststart` seeding and the Nomad Variable admin-password template both
confirmed working end to end, not just on the local dev agent. User
confirmed testing successful.

All work from this note (seeding idempotency, the `seed` task, the Nomad
Variable password template, `push-images.sh`) is committed — squashed into
`8105f93 Add dynamic host volume` on `refactor`.

## Open follow-ups

- If "after" (task-writes-its-own-variable) is ever wanted, the Task API
  address/socket details need confirming against the docs before
  implementing — not fully resolved in this research pass.
