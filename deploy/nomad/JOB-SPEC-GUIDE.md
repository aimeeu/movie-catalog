# Nomad Job Specification Guide

A block-by-block explanation of the four job specs in this directory, for anyone
contributing to `deploy/nomad/` who doesn't already know Nomad's HCL job spec
syntax cold. For *running* the jobs (prerequisites, verify steps, cleanup), see
[`README.md`](README.md) — this guide is about *reading and editing* them.

## Table of Contents

- [The four variants](#the-four-variants)
- [How this guide is organized](#how-this-guide-is-organized)
- [`variable` blocks](#variable-blocks)
- [The `job` block](#the-job-block)
- [The `group` block](#the-group-block)
- [The `network` block](#the-network-block)
- [The `volume` block](#the-volume-block)
- [The `service` block](#the-service-block)
- [The `check` block](#the-check-block)
- [The `connect` block](#the-connect-block)
- [The `task` block](#the-task-block)
- [The `lifecycle` block](#the-lifecycle-block)
- [Section-by-section comparison](#section-by-section-comparison)
- [Companion Consul config: `service-defaults/` and `intentions/`](#companion-consul-config-service-defaults-and-intentions)
- [Field choices that look arbitrary but aren't](#field-choices-that-look-arbitrary-but-arent)

---

## The four variants

| File | Job ID | Demonstrates |
| --- | --- | --- |
| `01-nomad-native-discovery.nomad.hcl` | `movie-catalog-nomad-sd` | Nomad's own service registry |
| `02-consul-discovery.nomad.hcl` | `movie-catalog-consul-sd` | Consul catalog + DNS |
| `03-consul-connect-upstreams.nomad.hcl` | `movie-catalog-mesh-upstreams` | Consul Connect, explicit `upstreams` |
| `04-consul-connect-transparent-proxy.nomad.hcl` | `movie-catalog-mesh-tproxy` | Consul Connect, `transparent_proxy` |

All four deploy the same three services (`database`, `backend`, `frontend`) built
from the same three Docker images. Only the networking/discovery plumbing differs
— that's deliberate, so you can diff any two files and see exactly one HashiCorp
networking pattern's worth of change.

## How this guide is organized

Rather than re-explain every block four times, this guide documents each HCL block
type **once**, in the order it appears top-to-bottom in a job spec, and calls out
where a variant deviates from the others. Read the
[section-by-section comparison](#section-by-section-comparison) table alongside the
files themselves if you're trying to spot what changed between two variants.

## `variable` blocks

Every job spec declares its overridable inputs at the top of the file:

```hcl
variable "frontend_port" {
  description = "Static host port the frontend listens on."
  type        = number
  default     = 8080
}
```

- `description` — shown by `nomad job validate` and `nomad job plan`; keep it
  accurate, it's the only documentation a future operator sees at the CLI.
- `type` / `default` — same semantics as Terraform. Override at run time with
  `-var`, e.g. `nomad job run -var="frontend_port=9090" 01-...hcl`.

`frontend_port` exists in all four files with a different default in each
(`8080`/`8081`/`8082`/`8083`) so all four jobs can run concurrently without a port
clash on the same client.

`deployment_platform` exists only in (a) and (b) — see
[Field choices that look arbitrary but aren't](#field-choices-that-look-arbitrary-but-arent)
for why it isn't needed in the mesh variants (c)/(d).

## The `job` block

```hcl
job "movie-catalog-nomad-sd" {
  group "database" { ... }
  group "backend"  { ... }
  group "frontend" { ... }
}
```

The string after `job` is the **job ID** — what you pass to `nomad job status`,
`nomad job stop`, etc. Each variant uses a distinct ID (see the table above) so all
four can be scheduled on the same cluster simultaneously without colliding at the
Nomad API level. (Whether they can *run correctly* at the same time is a separate
question — see the (c)/(d) constraint in [`README.md`](README.md).)

A job contains one `group` per independently-schedulable unit. This app always
uses three: `database`, `backend`, `frontend` — matching the three services
described in [`docs/design.md`](../../docs/design.md).

## The `group` block

```hcl
group "backend" {
  count          = 1
  shutdown_delay = "10s"

  network { ... }
  service { ... }
  task "backend" { ... }
}
```

- `count` — number of allocations (instances) of this group. Always `1` here;
  this is a demo, not a scaling exercise.
- `shutdown_delay` — on `nomad job stop`/reschedule, Nomad waits this long
  *after* deregistering the service (so consumers stop being routed to it) but
  *before* actually sending the stop signal to the task. Present in (b)/(c)/(d)
  (all Consul-registered) but **not** in (a) (Nomad-native): Consul's catalog and
  cached DNS/mesh lookups can lag a beat behind deregistration, so the grace
  period reduces the chance of a caller hitting a service that's already gone.
  Nomad-native lookups (the `nomadService` template function in (a)) re-render
  against Nomad's own registry directly, with no separate caching layer to drain.

## The `network` block

Three shapes appear across the four files:

**Host networking with a dynamic port** (backend/database in (a)/(b), frontend
in (a)/(b) uses a static port instead — see next bullet):

```hcl
network {
  port "http" {
    to = 5000
  }
}
```

`to` maps a Nomad-allocated (dynamic) host port to the container's listening
port. The task's `config.ports` list (see [The `task` block](#the-task-block))
references this port by its label (`"http"`).

**Host networking with a static port** (frontend in every variant — it's the
one thing an external browser needs a fixed address for):

```hcl
network {
  port "http" {
    static = var.frontend_port
    to     = 5000
  }
}
```

`static` pins the host port to a known, fixed value instead of letting Nomad pick
one — necessary because a human (or a load balancer config) needs to know the
port in advance.

**Bridge networking** (all groups in (c)/(d)):

```hcl
network {
  mode = "bridge"
}
```

`mode = "bridge"` gives the whole task group its own network namespace, which is
what lets Nomad's CNI plugins (`consul-cni`) install the Envoy sidecar and, for
(d), the `iptables` rules that intercept outbound connections for
`transparent_proxy`. Only the frontend group in (c)/(d) adds a `port "http"`
block inside `network` — it still needs a host-reachable static port for the
browser, layered on top of the bridge namespace.

**DNS forwarding** ((b) only):

```hcl
network {
  dns {
    servers = ["172.17.0.1"]
  }
}
```

Configures the task's container to use the given address as its DNS resolver.
`172.17.0.1` is the default Docker bridge gateway — reachable from inside the
container — where a local Consul agent's DNS interface can be queried. Without
this, the container's default resolver has no way to answer lookups like
`movie-catalog-database.service.dc1.global`, which (b)'s backend/frontend tasks
depend on (see [The `task` block](#the-task-block)). (a) doesn't need it (Nomad
template rendering, not DNS); (c)/(d) don't need it either (Envoy's sidecar
handles upstream resolution, not the app's own resolver).

## The `volume` block

Declared at the `group` level, in the `database` group of **every** variant —
the one thing all four job specs share identically, since Postgres's storage
need doesn't depend on which discovery/mesh pattern is in play:

```hcl
volume "data" {
  type   = "host"
  source = "movie-catalog-database-data"
  sticky = true
}
```

- `type = "host"` — a Nomad host volume (as opposed to `"csi"`). Specifically a
  **dynamic** host volume here: one created ahead of time with
  `nomad volume create` against the spec in
  [`volumes/database-data.hcl`](volumes/database-data.hcl), not a `static`
  host volume declared in the Nomad agent's own config file.
- `source` — must match the volume's registered `name`, not its generated ID.
  Nomad's scheduler uses this to constrain placement: the `database` group will
  only ever be scheduled on a client that actually has a volume by this name —
  automatic, no extra `constraint` block needed.
- `sticky = true` — on reschedule, Nomad rebinds the *same* volume to the *same*
  allocation rather than treating it as a fresh claim. Recommended by Nomad's
  own docs for stateful workloads on dynamic host volumes; without it you'd be
  relying on the source-name match alone.

The `database` task then claims it with a `volume_mount` (see
[The `task` block](#the-task-block)):

```hcl
volume_mount {
  volume      = "data"
  destination = "/var/lib/postgresql/data"
}
```

`volume` here refers to the volume block's *label* (`"data"`), not the
`source` name. `destination` is `postgres:16-alpine`'s `PGDATA` default — no
`PGDATA` env var override needed.

**Why this doesn't need a `parameters {}` block for ownership.** Nomad's
built-in `mkdir` plugin creates a fresh volume directory owned by whatever user
ran the Nomad client agent process, with no override needed only if that lines
up with what the container expects. On a cluster where the Nomad agent runs as
root and the task's docker `config` block sets no `user` (true for all four
variants here), the container starts as root too — and the official Postgres
image's entrypoint is specifically written to detect that, `chown` the mount to
the `postgres` user, and only then drop privileges. Confirmed live (both by
reading `client/hostvolumemanager/host_volume_plugin.go` in Nomad's own source
and by running it end-to-end) — see
`_context/wiki/2026-08-04-database-persistence-host-volumes-plan.md` for the
full spike writeup. A cluster that runs its Nomad agents as a non-root user, or
sets `config.user` on the database task, would need
`parameters { uid = "70" gid = "70" }` in the volume spec instead.

**Tradeoff worth knowing:** before this, the `database` group could schedule on
any eligible client. Now it's pinned to whichever one holds the volume — the
same tradeoff every stateful Nomad workload makes, not specific to this app.

## The `service` block

Declared at the `group` level (not inside `task`) — this is how Nomad registers
the whole allocation, not just a single task's port:

```hcl
service {
  name     = "movie-catalog-backend"
  provider = "nomad"          # or "consul"
  port     = "http"
  address  = attr.unique.network.ip-address

  check   { ... }
  connect { ... }             # mesh variants only
}
```

- `name` — the service name other tasks discover this by (via `nomadService`,
  Consul DNS, or a mesh upstream, depending on variant). Identical across all
  four variants for a given service — only the discovery *mechanism* changes.
- `provider` — `"nomad"` in (a) registers with Nomad's built-in registry only;
  `"consul"` in (b)/(c)/(d) registers with the Consul catalog instead.
- `port` — in host-networking variants ((a)/(b)), this is the network port
  *label* declared above (`"http"`, `"db"`). In bridge-mode mesh variants
  ((c)/(d)), it's the literal container listen port as a string (`"5000"`,
  `"5432"`) — there's no named port label to reference because the app binds
  directly inside the shared bridge namespace.
- `address` — pins the registered address explicitly
  (`attr.unique.network.ip-address`, the Nomad client's routable IP) rather than
  relying on Nomad's default address-detection, which works by accident on a
  Multipass/bare-metal client but resolves to a private VPC IP on AWS — not
  reachable by an external browser. The frontend service additionally ternaries
  on `var.deployment_platform` to register the EC2 public hostname instead, when
  set to `"aws"`. **Only present in (a)/(b)** — (c)/(d)'s bridge-mode Connect
  services don't set `address`; the sidecar's own bridge-namespace addressing
  handles that differently, and forcing it isn't needed (or supported the same
  way) for Connect-registered services.

## The `check` block

```hcl
check {
  type     = "http"
  path     = "/healthz"
  interval = "10s"
  timeout  = "3s"
  expose   = true   # mesh variants only
}
```

- `type` — `"tcp"` (database in (a)/(b) — Postgres has no HTTP endpoint) or
  `"http"` with a `path` (backend/frontend everywhere — both expose `/healthz`).
- `expose` — **mesh variants only ((c)/(d)), and only on backend/frontend.**
  Connect-enabled services only accept mTLS traffic through the sidecar, so the
  Consul agent running this check has no other way to reach a plaintext
  `/healthz` — `expose = true` auto-generates a plaintext path through the
  Envoy sidecar for exactly this check. Without it, you'd have to hand-roll an
  equivalent expose path yourself, or the check can't reach the app at all.
- The database group in (c)/(d) has **no check block**. Nomad's Connect
  validation rejects TCP checks outright on Connect-enabled services
  (`nomad job validate` fails with "tcp checks are not valid for Connect enabled
  services"), and Postgres has no HTTP endpoint to substitute — so the check is
  dropped rather than faked.

## The `connect` block

Only in (c)/(d), inside `service`. Three shapes:

**Callee with no outbound calls of its own** (database):

```hcl
connect {
  sidecar_service {}
}
```

Just an Envoy sidecar for inbound traffic — database never calls anything else.

**Explicit upstream** ((c) only, on backend and frontend):

```hcl
connect {
  sidecar_service {
    proxy {
      upstreams {
        destination_name = "movie-catalog-database"
        local_bind_port  = 5432
      }
    }
  }
}
```

Declares exactly one upstream by name; Envoy binds it locally at
`127.0.0.1:<local_bind_port>` inside the task's network namespace, and the app
connects to that fixed local address (see `DATABASE_URL`/`BACKEND_API_URL` in
[The `task` block](#the-task-block)) instead of doing its own service discovery.
`local_bind_port` must not collide with any port already in use inside that same
bridge namespace — frontend's upstream to backend binds `5001`, not `5000`, precisely
because `5000` is the frontend app's own listen port; reusing it produces the same
"address already in use" failure as skipping `local_bind_port` entirely.

**Transparent proxy** ((d) only, on backend and frontend):

```hcl
connect {
  sidecar_service {
    proxy {
      transparent_proxy {}
    }
  }
}
```

No `upstreams` block at all — `consul-cni` installs `iptables` rules that
transparently redirect outbound traffic to the right Envoy sidecar based on the
destination address. The app calls its upstream's plain virtual-IP DNS name
(`movie-catalog-backend.virtual.global`) as if it were a normal remote host; the
redirect (and mTLS) happens beneath the app without any code or config change.
This is *why* the same Docker image works unmodified across every variant — (d)
is the pattern that requires the least amount of networking awareness baked into
the app itself.

## The `task` block

```hcl
task "backend" {
  driver = "docker"

  config {
    image = "movie-catalog-backend:v1"
    ports = ["http"]        # host-networking variants only
  }

  env {
    SECRET_KEY = "dev-backend-secret"
    APP_CONFIG = "movie_catalog_backend.config.ProductionConfig"
  }

  template { ... }          # (a) only

  restart {                 # backend/frontend in every variant
    attempts = 3
    delay    = "10s"
    interval = "2m"
    mode     = "delay"
  }

  resources {
    cpu    = 200
    memory = 256
  }
}
```

- `driver = "docker"` — every task in every variant uses the Docker driver;
  there's no other workload type in this repo.
- `config.image` — always an explicit `:v1` tag, never `:latest`. Nomad's Docker
  driver only skips a redundant pull for a non-`:latest` tag that's already
  present locally; `:latest` always attempts a pull, which fails offline/
  air-gapped and silently overwrites what "the same tag" means between clients.
- `config.ports` — lists the network port *labels* (from the group's `network`
  block) this task's container should have Docker-published. **Omitted
  entirely in bridge-mode variants (c)/(d).** Declaring `ports = [...]` together
  with `network.mode = "bridge"` makes Docker's own port-publish mechanism and
  Nomad's CNI-managed bridge networking both try to manage the same port,
  which fails the container start outright (`address already in use`, on its
  *own* listen port). In bridge mode, the `network.port` stanza (with
  `static`/`to`) is all the CNI plugin needs.
- `env` — static environment variables, identical in shape across variants.
  `DATABASE_URL` and `BACKEND_API_URL` are the two values that actually differ
  per variant — see the [comparison table](#section-by-section-comparison).
- `template` — **(a) only.** Renders the output of Nomad's `nomadService`
  template function (a live query against Nomad's own service registry) to a
  file, then `env = true` re-parses that file's contents as additional
  environment variables:

  ```hcl
  template {
    data        = <<EOH
  {{ range nomadService "movie-catalog-database" }}
  DATABASE_URL = "postgresql+psycopg://movie_catalog:movie_catalog@{{ .Address }}:{{ .Port }}/movie_catalog"
  {{ end }}
  EOH
    destination = "local/env.txt"
    env         = true
  }
  ```

  This is (a)'s entire discovery mechanism — no Consul, no DNS, just a
  Nomad-native lookup re-rendered live and re-injected as an env var whenever the
  upstream's registration changes.
- `restart` — **on `backend` and `frontend` in every variant** (not on
  `database`, which has no upstream dependency of its own). Overrides Nomad's
  default restart policy (`attempts = 2`, `interval = "30m"`, `mode = "fail"`)
  to keep retrying indefinitely (`mode = "delay"`) instead of permanently
  failing the allocation after two quick attempts. This exists because of a
  real cold-start race: Nomad has no `depends_on`-style ordering between
  groups, so on a fresh deploy `backend` can start (and, in (a), render an
  *empty* `nomadService` template) before `database` finishes initializing
  Postgres and passing its health check — and Nomad's default policy gives up
  faster than a cold Postgres typically becomes healthy, leaving the alloc
  stuck `failed` until someone runs `nomad job run` again by hand. `mode =
  "delay"` makes that recovery automatic. In (b)/(c)/(d), `DATABASE_URL`/
  `BACKEND_API_URL` are static strings rather than a template, so the task
  won't crash on boot the way (a)'s does — but its first real DB
  query/health check still fails until the upstream is actually reachable, so
  the same generous restart policy applies there too, for consistency and to
  ride out that same startup window automatically.
- `resources` — `cpu` (MHz) and `memory` (MB) request. Sized generously for a
  demo (`200`–`300` cpu, `256` memory per task) rather than tuned; not
  representative of production sizing.

## The `lifecycle` block

Only on the `seed` task, a second task in the `backend` group (alongside
`backend` itself) present in **every** variant:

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

  env { ... }        # duplicated from the `backend` task — see below
  restart { ... }     # same shape as `backend`'s own restart block

  resources {
    cpu    = 100
    memory = 128
  }
}
```

- `hook = "poststart"` — starts once every non-lifecycle ("main") task in the
  *same group* is running. Here that's `backend`'s main task — the one thing
  `seed` actually needs, since seeding goes through the app's own database
  connection, not a direct Postgres client.
- `sidecar = false` — this task is ephemeral: it runs to completion once and
  is not restarted after success (unlike `sidecar = true`, for a long-lived
  task that should keep running alongside `backend`'s main task, e.g. a log
  shipper).
- **Why this isn't on the `database` task instead.** Two independent reasons,
  either one sufficient on its own:
  1. `lifecycle` hooks only coordinate tasks *within the same group* — they
     can't reach across from `database`'s group into `backend`'s (or
     vice versa).
  2. Seeding needs the `flask` CLI and this app's SQLAlchemy models, which
     only exist in the `movie-catalog-backend` image. `database`'s image is
     bare `postgres:16-alpine` — no Python, no app code, no schema of its own
     (see [`docs/design.md`](../../docs/design.md#project-structure)).
- `config.command`/`config.args` — overrides the image's default `CMD`
  (`gunicorn -b 0.0.0.0:5000 wsgi:app`) to run `flask --app
  movie_catalog_backend seed-db` instead. Same image as `backend`, different
  entrypoint.
- **`env` (and, in variant (a), `template`) are duplicated from the `backend`
  task**, not shared. Nomad HCL2 has no `locals {}` block to factor out a
  single copy — each task in a group has its own independent `env`/`template`
  config, even when, as here, the values need to be identical. Keep both in
  sync by hand if either changes.
- **Why `seed` needs its own `restart` block, not just `backend`'s.** These
  are two separate tasks with independent restart policies — `backend`
  having a generous one doesn't cover `seed`. Same `mode = "delay"` reasoning
  as `backend`'s own block: `flask seed-db` can fail to connect if it starts
  before `database` is actually reachable (poststart only guarantees
  `backend`'s *main task* is running, not that `database` is ready — Nomad
  has no cross-group ordering at all), and Nomad's default restart policy
  gives up faster than a cold Postgres typically becomes healthy.
- **Why this is safe to let re-run on every future alloc restart, not just
  the first deploy.** `flask seed-db`'s `load_data()` checks for an existing
  `admin` user first and returns immediately if found — see
  `backend/movie_catalog_backend/seed_data.py`. Without that guard, a second
  run would hit `User.username`'s unique constraint on the `"admin"` row and
  crash every time `seed` fires on an already-seeded volume (which, thanks to
  [the `volume` block](#the-volume-block), is every deploy after the first).
- In bridge-mode variants (c)/(d), `seed` needs no `connect {}` of its own.
  `connect` is declared once, at the group's `service` level — every task in
  that group (including `seed`) already shares the same bridge network
  namespace as `backend`, and therefore the same Envoy upstream/transparent-
  proxy redirect rules, without any per-task mesh configuration.

### Optional: a deterministic admin password via a Nomad Variable

A second `template` block on `seed`, present in every variant, lets an
operator pre-set the seeded admin password instead of getting a random one:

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

- `nomadVar "<path>"` reads a [Nomad
  Variable](https://developer.hashicorp.com/nomad/docs/concepts/variables) —
  encrypted, Raft-replicated key/value data, separate from `service`/`check`
  registrations. **It blocks the template render until the path exists** if
  called directly on a path that isn't there yet — wrapping it in `{{ if
  nomadVarExists "<path>" }}` avoids that: if the variable was never created,
  the whole block renders to nothing (no `SEED_ADMIN_PASSWORD` line at all),
  and `seed_data.py`'s existing random-password fallback applies exactly as
  before. Nothing breaks if you never touch this.
- The path (`nomad/jobs/<job-id>/backend/seed`) is **every task's own
  implicit Nomad Variables path** (`nomad/jobs/$job_id/$task_group/$task_name`)
  — every task automatically has read/list access to it via its workload
  identity, with **no ACL policy setup required**. This is why the path
  literal differs per variant (matching each file's own `job "..."` ID) —
  not something that needs explaining as a cross-variant inconsistency, it's
  just each variant addressing its own job.
- To use it: `nomad var put nomad/jobs/movie-catalog-nomad-sd/backend/seed
  admin_password=<your-password>` once, before (or after — the template
  re-renders live on change, same as the `nomadService` ones do) running the
  job. Retrieve it later with `nomad var get <same path>` — durable in
  Nomad's own state, unlike the generated-password log line, which is a
  one-time print that Nomad eventually garbage-collects. See
  [`README.md`](README.md#seeding-the-database).
- This only covers *reading* a pre-set value. Nomad Variables also support a
  task *writing* one back (e.g. having `seed` generate a password and store
  it itself) — deliberately not implemented here. That direction needs an
  `identity { env = true }` block for a usable token, plus an **explicit**
  ACL policy scoped to that exact job/group/task (`nomad acl policy apply
  -job ... -group backend -task seed ...`) — the implicit access every task
  gets is read/list only, not write — plus something inside the container
  able to call Nomad's API. More moving parts and more privilege granted to
  a task for comparatively little benefit over this read-only direction.

## Section-by-section comparison

| Section | (a) native | (b) Consul DNS | (c) mesh, upstreams | (d) mesh, tproxy |
| --- | --- | --- | --- | --- |
| `network.mode` | host (default) | host (default) | `bridge` | `bridge` |
| `network.dns` | — | `172.17.0.1` | — | — |
| `database` group `volume`/`volume_mount` | identical | identical | identical | identical |
| `backend`/`frontend` `restart` block | identical | identical | identical | identical |
| `backend` group `seed` task | identical | identical | identical | identical |
| `service.provider` | `nomad` | `consul` | `consul` | `consul` |
| `service.address` | set | set | unset | unset |
| `group.shutdown_delay` | — | `10s` | `10s` | `10s` |
| `check` on database | tcp | tcp | — (rejected) | — (rejected) |
| `check.expose` | — | — | `true` | `true` |
| `connect` block | — | — | `upstreams` | `transparent_proxy` |
| backend's `DATABASE_URL` | via `template`/`nomadService` | `...service.dc1.global` | `127.0.0.1:5432` | `...virtual.global` |
| frontend's `BACKEND_API_URL` | via `template`/`nomadService` | `...service.dc1.global` | `127.0.0.1:5001` | `...virtual.global` |
| Consul config needed | none | none | `service-defaults/` + `intentions/` | `service-defaults/` + `intentions/` |

## Companion Consul config: `service-defaults/` and `intentions/`

(c) and (d) both depend on Consul config entries that live *outside* the job
spec files, under [`service-defaults/`](service-defaults/) and
[`intentions/`](intentions/):

- **`service-defaults/*.hcl`** sets each service's `Protocol` (`http` or `tcp`).
  Consul Connect needs to know this up front to decide whether a service gets
  L7 features (like the `expose` path routing the `check` block relies on) —
  it can't infer protocol from traffic the way a plain TCP proxy could.
- **`intentions/*.hcl`** are the mesh's allow-list. Consul Connect denies mesh
  traffic between two services by default unless an intention explicitly allows
  it — `intentions/backend.hcl` allows `movie-catalog-frontend` to call
  `movie-catalog-backend`, `intentions/database.hcl` allows
  `movie-catalog-backend` to call `movie-catalog-database`. No intention exists
  allowing frontend to call database directly, matching the app's own
  architecture (frontend never talks to the database — see
  [`docs/design.md`](../../docs/design.md#architecture)).

Apply both with `consul config write <file>` before running (c) or (d) — see
[`README.md`](README.md#running-a-variant) for the exact commands. Both variants
share the *same* config entries; you don't need to re-apply them if you already
ran the other mesh variant once.

## Field choices that look arbitrary but aren't

A few decisions in these files exist because of a bug found by actually running
the job on a cluster, not from reading the docs up front. Worth knowing before
you "simplify" one of these back to what looks like the obvious version:

- **No `ports = [...]` in bridge-mode task `config` blocks.** See
  [The `task` block](#the-task-block) — this combination fails the container
  start, not just the health check.
- **`local_bind_port = 5001` for frontend's upstream to backend, not `5000`.**
  See [The `connect` block](#the-connect-block) — `5000` collides with the
  frontend app's own listen port inside the shared bridge namespace.
- **No `check` block on the database service in (c)/(d).** `nomad job validate`
  rejects TCP checks on Connect-enabled services outright; there's no HTTP
  endpoint to substitute.
- **`deployment_platform` and explicit `service.address` only in (a)/(b).**
  Bridge-mode Connect services in (c)/(d) don't set `address` — mirrors the
  upstream reference examples this repo is modeled on, since the sidecar's own
  bridge-namespace addressing works differently.
- **`nomad job run` on an unchanged job ID after rebuilding an image with the
  same `:v1` tag does an in-place update, not a fresh allocation** — same alloc
  ID, no new container created from the new image layer *unless* you also
  `nomad alloc restart <alloc-id> <task>`. Easy to mistake for "my change didn't
  ship" when it actually means "the old container is still running."
- **`backend`/`frontend` need a non-default `restart` block, or a fresh
  cold-start deploy can strand them permanently `failed`.** Confirmed live on
  (a): `backend` started before `database` had finished initializing Postgres
  and passing its health check, its `nomadService` template rendered empty,
  Flask-SQLAlchemy raised `RuntimeError: Either 'SQLALCHEMY_DATABASE_URI' or
  'SQLALCHEMY_BINDS' must be set.` on boot, and the container kept crashing —
  burning through Nomad's default restart budget (2 attempts in 30m) in under
  a minute, well before the cold database became healthy. `mode = "delay"`
  (see [The `task` block](#the-task-block)) fixes it by never permanently
  giving up locally; without it, recovery requires a manual `nomad job run` to
  trigger a fresh evaluation once the dependency is actually ready.
