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
  these jobs, tagged `:v1` (**never** `:latest` — Nomad's Docker driver only skips a
  pull attempt for non-`:latest` tags already present locally; `:latest` always
  tries to pull). `database`'s Dockerfile is trivial enough to build directly on
  each client (`docker build -t movie-catalog-database:v1 database/`); `backend`/
  `frontend` need `docker save` + transfer + `docker load` if your clients can't
  reach wherever you build them — or a shared registry so each client just
  `docker pull`s directly.
- If your Nomad clients span more than one CPU architecture (e.g. an arm64
  Multipass VM alongside an amd64 cloud instance), a plain `docker build` on
  one machine won't produce a working image for the other. See
  [Building Docker Images](../../docs/design.md#building-docker-images) in
  `docs/design.md` for multi-arch (`arm64`/`amd64`) build instructions.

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

Nomad-scheduled Postgres has no persistent volume in these job specs — data is
lost on any restart/reschedule. After every fresh deploy:

```bash
nomad job status movie-catalog-nomad-sd   # find the backend alloc ID
nomad alloc exec -task backend <alloc-id> flask --app movie_catalog_backend seed-db
```

This prints a generated admin password once — save it. Use `--drop` to wipe and
re-seed an already-seeded database (also generates a fresh password).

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
