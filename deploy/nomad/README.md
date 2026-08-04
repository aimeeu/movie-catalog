# Movie Catalog — Nomad/Consul deployment

Four job spec variants, same three Docker images (`movie-catalog-frontend:v1`,
`movie-catalog-backend:v1`, `movie-catalog-database:v1`), each demonstrating a
different HashiCorp service discovery / service mesh pattern. Only how each task's
peer address (`BACKEND_API_URL`, `DATABASE_URL`) gets injected differs — the
application code is identical across all four.

This file covers prerequisites and how to run/verify each variant. For a
block-by-block explanation of what each section of the job specs actually does,
see [`JOB-SPEC-GUIDE.md`](JOB-SPEC-GUIDE.md).

| File | Demonstrates | Needs Consul? | Needs service mesh? |
| --- | --- | --- | --- |
| `01-nomad-native-discovery.nomad.hcl` | Nomad's own service registry | No | No |
| `02-consul-discovery.nomad.hcl` | Consul catalog + DNS | Yes | No |
| `03-consul-connect-upstreams.nomad.hcl` | Consul Connect, explicit `upstreams` | Yes | Yes |
| `04-consul-connect-transparent-proxy.nomad.hcl` | Consul Connect, `transparent_proxy` | Yes | Yes (+ `consul-cni`) |

## Prerequisites

- A Nomad + Consul cluster with real Linux clients — Consul Connect service mesh
  cannot run on a bare macOS/Windows Nomad client (`-dev-connect` is Linux-only,
  enforced in Nomad's source). Patterns (a)/(b) have no such restriction.
- For (c)/(d): the cluster needs workload identity and service mesh enabled (Consul
  JWT auth method, `consul-cni` installed on clients) — not just service discovery.
  Verify with `consul acl auth-method list` (expect an entry like
  `nomad-workloads`) and `nomad node status -verbose <client-id> | grep
  consul-cni`.
- Cluster credentials sourced into your shell (`NOMAD_ADDR`, `NOMAD_TOKEN`,
  `CONSUL_HTTP_ADDR`, `CONSUL_HTTP_TOKEN`, and the relevant CA certs) — however your
  cluster provisions those.
- The three images built and present on every Nomad client that might schedule
  these jobs, tagged `:v1` (**never** `:latest` — Nomad's Docker driver only
  skips a pull attempt for non-`:latest` tags already present locally; `:latest`
  always tries to pull). Refer to the [Getting images onto every Nomad
  client](#getting-images-onto-every-nomad-client) section for instructions.
  This is the single most common thing to trip up a first run.
- If your Nomad clients span more than one CPU architecture (e.g. an arm64
  Multipass VM alongside an amd64 cloud instance), a plain `docker build` on
  one machine won't produce a working image for the other. Refer to
  [Building Docker Images](../../docs/design.md#building-docker-images) in
  `docs/design.md` for multi-arch (`arm64`/`amd64`) build instructions.

### Getting images onto every Nomad client

Each Nomad client's Docker daemon has its own separate image store — it is
**not** the same store as the one your local `docker build`/`docker compose
build` populated. If an image isn't already sitting in a given client's own
Docker, Nomad's Docker driver falls back to a registry pull, and since these
are private, local-only `:v1` tags that don't exist on Docker Hub, that pull
fails:

```text
Driver Failure: Failed to pull `movie-catalog-database:v1`: Error response
from daemon: pull access denied for movie-catalog-database, repository does
not exist or may require 'docker login'
```

**You do not need to push these images to Docker Hub (or any registry) to fix
this** — that's disproportionate for private demo images. Two options instead:

**Option A — build directly on each client.** Works well for `database`
(its Dockerfile has no `COPY`, so no repo sync needed):

```bash
docker build -t movie-catalog-database:v1 database/
```

`backend`/`frontend` `COPY . .` real app code, so this option means getting
the whole repo onto each client first — usually more hassle than Option B.

**Option B — build once, ship the image tarball to every client.** No
registry, and no architecture concerns as long as your build machine and every
client share a CPU architecture (e.g. an Apple Silicon Mac building for arm64
Multipass VMs):

```bash
# once, on whichever machine already has the three images built
docker save movie-catalog-backend:v1 movie-catalog-frontend:v1 movie-catalog-database:v1 \
  -o /tmp/movie-catalog-images.tar

# repeat per client that might schedule these tasks — substitute your own
# transfer mechanism; this example uses Multipass
multipass transfer /tmp/movie-catalog-images.tar <client-name>:/tmp/movie-catalog-images.tar
multipass exec <client-name> -- docker load -i /tmp/movie-catalog-images.tar
```

If your cluster is Multipass-based,
[`scripts/push-images.sh`](scripts/push-images.sh) does exactly this for all
three images across every client automatically — it discovers client VMs via
`multipass list` (any instance name containing `"client"`), rebuilds all
three images fresh, and transfers/loads onto each one:

```bash
deploy/nomad/scripts/push-images.sh
```

`nomad node status` lists your cluster's client names/IDs if you're not sure
which clients might schedule a given task. If your clients *can* all reach a
shared registry, `docker push`/pulling an equivalent tag from there works too
— just keep the explicit `:v1` tag either way, for the reason above.

One thing this project's dynamic host volume (see [Creating the database
volume](#creating-the-database-volume)) changes: the `database` group is now
pinned to whichever client holds that volume — `nomad node status <id>` shows
`Host Volumes = movie-catalog-database-data` on that one. `backend`/`frontend`
have no such pin and can land on any client, so give all of them the image,
not just the one running `database`.

## Creating the database volume

All four variants mount a Nomad dynamic host volume at the `database` group's
Postgres data directory, so data survives `nomad job stop`/reschedule. Create it
once per environment, before running any variant for the first time (no need to
re-create it if you already ran a different variant — all four reference the
same volume by name):

```bash
nomad volume create deploy/nomad/volumes/database-data.hcl
```

This uses Nomad's built-in `mkdir` plugin (no extra install) and pins the
`database` group to whichever client the volume lands on. See
[`JOB-SPEC-GUIDE.md`](JOB-SPEC-GUIDE.md#the-volume-block) for what the spec
does and why no `parameters {}` override is needed for Postgres's ownership
requirements.

## Running a variant

```bash
nomad job validate deploy/nomad/01-nomad-native-discovery.nomad.hcl
nomad job run deploy/nomad/01-nomad-native-discovery.nomad.hcl
```

Each job spec exposes a `frontend_port` variable for the static host port the
frontend listens on (defaults: (a) `8080`, (b) `8081`, (c) `8082`, (d) `8083` — kept
distinct by default so all four can run concurrently, except for the (c)/(d)
constraint below). Override it with `-var` if the default is already in use or
your deployment target requires a specific port:

```bash
nomad job run -var="frontend_port=9090" deploy/nomad/01-nomad-native-discovery.nomad.hcl
```

For (c)/(d), apply the Consul config entries first (same ones for both — no need to
re-apply if you already ran one):

```bash
consul config write deploy/nomad/service-defaults/database.hcl
consul config write deploy/nomad/service-defaults/backend.hcl
consul config write deploy/nomad/service-defaults/frontend.hcl
consul config write deploy/nomad/intentions/database.hcl
consul config write deploy/nomad/intentions/backend.hcl
```

## Seeding the database

Seeding is automatic — the `backend` group has a `poststart` `seed` task that
runs `flask seed-db` once `backend`'s main task is up, on every deploy. It's
idempotent (skips if an `admin` user already exists), so it's a no-op on every
redeploy after the first — you don't need to run anything by hand. See
[`JOB-SPEC-GUIDE.md`](JOB-SPEC-GUIDE.md#the-lifecycle-block) for how it works.

**Prefer a deterministic password instead of a generated one?** Pre-set it as
a [Nomad Variable](https://developer.hashicorp.com/nomad/docs/concepts/variables)
before (or after) running the job — no ACL policy setup needed, since every
task already has read access to its own implicit variable path:

```bash
nomad var put nomad/jobs/movie-catalog-nomad-sd/backend/seed \
  admin_password=<your-password>
```

(Substitute the job ID for whichever variant you're running —
`movie-catalog-consul-sd`, `movie-catalog-mesh-upstreams`, or
`movie-catalog-mesh-tproxy` — the path is always `nomad/jobs/<job-id>/backend/seed`.)
`seed_data.py` picks this up the same way it already picks up
`SEED_ADMIN_PASSWORD` for docker-compose/CI. Retrieve it anytime later with
`nomad var get <same path>` — durable in Nomad's own state, unlike the
generated-password log line below. See
[`JOB-SPEC-GUIDE.md`](JOB-SPEC-GUIDE.md#optional-a-deterministic-admin-password-via-a-nomad-variable)
for how it works.

If you don't set this, the generated admin password is only printed once, to
the `seed` task's own logs — capture it soon after the *first* deploy. Every
later redeploy's `seed` task just logs "already seeded" and never reprints
it, and Nomad eventually garbage-collects a terminal allocation's logs, so
there's no way to retrieve the original password once both of those have
happened:

```bash
BACKEND_ALLOC=$(nomad job allocs -t \
  '{{range .}}{{if and (eq .TaskGroup "backend") (eq .ClientStatus "running")}}{{.ID}}{{end}}{{end}}' \
  movie-catalog-nomad-sd)

nomad alloc logs -task seed "$BACKEND_ALLOC"
```

If you've already lost it, two ways to recover — pick based on whether you
care about keeping the existing categories/movies:

- **Reset just the password, keep the data** — `flask shell` is a built-in
  Flask CLI command, no code changes needed:

  ```bash
  nomad alloc exec -task backend "$BACKEND_ALLOC" flask --app movie_catalog_backend shell
  ```

  then, inside the shell:

  ```python
  from movie_catalog_backend.models import User
  from movie_catalog_backend.extensions import db
  from movie_catalog_backend.auth import hash_password
  u = User.query.filter_by(username="admin").first()
  u.password_hash = hash_password("your-new-password")
  db.session.commit()
  ```

- **Wipe and re-seed with a fresh generated password** — simpler, but
  destroys all existing categories/movies too, not just the password:

  ```bash
  nomad alloc exec -task backend "$BACKEND_ALLOC" flask --app movie_catalog_backend seed-db --drop
  ```

This prints a generated admin password once — save it. Use `--drop` to wipe and
re-seed an already-seeded database (also generates a fresh password). You'd only
need to re-seed after `nomad volume delete`ing and re-creating the volume (see
[Cleaning up](#cleaning-up)) — not after a normal stop/restart.

## Verifying

Find the frontend's reachable address:

```bash
nomad service info movie-catalog-frontend
```

Open it in a browser, or exercise the golden path with curl (browse → login → add
→ edit → delete). For (c)/(d), also check the sidecar came up clean:

```bash
nomad alloc status <alloc-id>   # look for the connect-proxy-movie-catalog-<service> task, 0 restarts
nomad alloc logs -task connect-proxy-movie-catalog-<service> <alloc-id>
```

For (d) specifically, confirm the virtual-IP DNS interception is actually
happening (not silently falling back to a direct, non-mesh connection):

```bash
nomad alloc exec -task frontend <alloc-id> sh -c \
  "getent hosts movie-catalog-backend.virtual.<your-consul-domain>"
# should return a 240.0.0.0/8 address, not a real node IP
```

## Known constraint: (c) and (d) can't run at the same time

Both register Connect-enabled instances of the same Consul service names
(`movie-catalog-database`, `movie-catalog-backend`, `movie-catalog-frontend`).
Consul's catalog is keyed by service name, not job ID, so Envoy's mesh routing
doesn't distinguish which job an instance belongs to — running both simultaneously
causes a caller's traffic to be load-balanced across *both* jobs' instances
(confirmed live: seeding a freshly deployed (d) hit (c)'s already-seeded database
instead of its own). Stop one before starting the other:

```bash
nomad job stop movie-catalog-mesh-upstreams
nomad job run deploy/nomad/04-consul-connect-transparent-proxy.nomad.hcl
```

(a) and (b) are unaffected — (a) uses Nomad's own registry entirely, and (b)'s
services have no `connect{}` block so they're never eligible as mesh upstream
endpoints for (c)/(d).

## Cleaning up

```bash
nomad job stop -purge movie-catalog-nomad-sd
nomad job stop -purge movie-catalog-consul-sd
nomad job stop -purge movie-catalog-mesh-upstreams
nomad job stop -purge movie-catalog-mesh-tproxy

consul config delete -kind service-intentions -name movie-catalog-backend
consul config delete -kind service-intentions -name movie-catalog-database
consul config delete -kind service-defaults -name movie-catalog-frontend
consul config delete -kind service-defaults -name movie-catalog-backend
consul config delete -kind service-defaults -name movie-catalog-database
```

The database volume outlives any single job (it's shared across all four
variants), so it isn't removed by `job stop -purge`. Delete it explicitly if you
want a genuinely clean slate — this permanently destroys the Postgres data:

```bash
nomad volume delete -type=host movie-catalog-database-data
```
