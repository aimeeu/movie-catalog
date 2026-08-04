# Movie Catalog: persisting database data across restarts (dynamic host volumes) — spike + plan

Follow-up to `2026-08-03-service-split-nomad-consul-plan.md`. None of the four Nomad
job spec variants declare a volume for the `database` group — Postgres writes to
`/var/lib/postgresql/data` inside the container, which is ephemeral, so any
restart/reschedule loses all data (documented today as a known gotcha in
`docs/design.md` and `deploy/nomad/JOB-SPEC-GUIDE.md`). This note captures the
research behind fixing that with Nomad **dynamic host volumes**, a permissions
spike that resolved the one real open question, and the ACL/cluster-provisioning
question the user asked directly.

## Goal

Make the `database` group's data survive `nomad job stop`/reschedule/restart, in
all four job spec variants, using Nomad dynamic host volumes (Nomad ≥ v1.8; this
project's cluster runs v2.0.4 via
`~/Dev/github/hashicorp-education/nomad-infrastructure`).

## Why dynamic host volumes, not the alternatives

- **`ephemeral_disk`** — doesn't survive a reschedule to a different node; no
  better than what exists today.
- **Static host volumes** (`client.host_volume` blocks in the agent config file)
  — work, but require editing `nomad-infrastructure`'s Ansible role and
  restarting every Nomad client to add/change one. Dynamic host volumes are
  created at runtime via `nomad volume create`, no agent config change, no
  restart.
- **CSI volumes** — the "real" answer for production, but need an external CSI
  plugin (EBS, etc.) deployed and configured — disproportionate for a demo app
  on a Multipass/bare-metal cluster with local disks.

Dynamic host volumes are the right size for this project: no cluster
reconfiguration, one `nomad volume create` per environment, and a `volume`/
`volume_mount` stanza in the job spec.

## Spike: does the `mkdir` plugin's default ownership break Postgres init?

This was flagged as the one real open risk in the original plan: dynamic host
volumes created with Nomad's built-in `mkdir` plugin are just an empty directory
— if it ends up owned by the wrong user, Postgres's `initdb` could fail with a
permission error the first time a job mounts it.

**Source-level facts** (read directly from the Nomad source checked out at
`~/Dev/github/hashicorp/nomad`, `client/hostvolumemanager/host_volume_plugin.go`):

- `HostVolumePluginMkdir.Create()` creates `<host_volumes_dir>/<volume-id>` via
  `os.MkdirAll` + `os.Chmod`, then `os.Chown`.
- Defaults (`decodeMkdirParams`): `mode = 0700`, `uid = -1`, `gid = -1`. In Go,
  `-1` for `os.Chown` means "leave this unchanged" — so a freshly created volume
  directory is owned by whichever user *ran the Nomad client agent process*, not
  some fixed value. `mode`/`uid`/`gid` are all overridable per-volume via the
  volume spec's `parameters {}` block if needed.

**Checked against this project's actual cluster** (`nomad-infrastructure`):

- `ansible/roles/nomad/templates/nomad.service.j2` sets `User={{ nomad_user }}` /
  `Group={{ nomad_group }}` on the systemd unit; `ansible/roles/nomad/defaults/main.yaml`
  sets `nomad_user: "root"` / `nomad_group: "root"`. So on every client in this
  cluster, a new dynamic host volume directory will be owned **root:root, mode
  0700**.
- None of the four `deploy/nomad/*.nomad.hcl` files set a `user` field on the
  `database` task's `config` block, so the container's entry process runs as the
  image's own default — which for `postgres:16-alpine` is root.
- Confirmed directly: `docker run --rm postgres:16-alpine sh -c "id postgres"` →
  `uid=70(postgres) gid=70(postgres)`, `PGDATA=/var/lib/postgresql/data`. The
  official image's `docker-entrypoint.sh` is written specifically to handle a
  root-owned bind/host-mounted data directory: when it detects it's running as
  root, it logs `fixing permissions on existing directory ... ok`, `chown -R
  postgres:postgres "$PGDATA"`, then re-execs as uid 70 before actually starting
  `postgres`. This is a deliberate, documented feature of the image for exactly
  this scenario, not a lucky accident.
- **Live-tested locally** (Docker Desktop for macOS): bind-mounted a fresh,
  root-owned, mode-0700 empty directory (simulating the `mkdir` plugin's default
  output) at `/var/lib/postgresql/data` in `postgres:16-alpine`. Ran it two ways
  — default (container starts as root) and forced `--user 70:70` (container
  starts directly as the `postgres` uid, no root step at all). **Both
  initialized and started cleanly**, `fixing permissions on existing directory
  ... ok` present in the first run's log.
- **Caveat on that local test:** Docker Desktop for macOS proxies bind mounts
  through a Linux VM plus a virtiofs/gRPC-FUSE bridge that is known not to
  always enforce POSIX ownership/permission checks with the same strictness as
  a native Linux host (this project's actual Nomad clients, per
  `nomad-infrastructure`, are always real Linux — Multipass or bare metal/cloud).
  Treat the local result as *corroborating* the source-level reasoning above,
  not as a substitute for confirming on the real cluster — that's already
  covered by the plan's final "seed → stop → restart → confirm data survived"
  verification step.
- Also checked whether Docker user-namespace remapping (`userns-remap`) is
  configured anywhere in `nomad-infrastructure`'s Ansible roles — it isn't.
  (`userns-remap` is the one Docker daemon setting that would break the "the
  container's root can freely chown a pre-existing root-owned directory"
  assumption, by mapping container-root to an unprivileged host uid.)

**Conclusion:** no `parameters { uid = ... gid = ... mode = ... }` override is
needed in the dynamic host volume spec. The `mkdir` plugin's defaults, combined
with this cluster running the Nomad agent as root and this project's job specs
never overriding the database task's `user`, already line up with what the
official Postgres image expects. Worth documenting *why* rather than leaving it
looking like an accident, since the failure mode (wrong owner → `initdb`
permission error) is real and well known — it just doesn't apply here.

## ACL: does `nomad-infrastructure` need to change?

Direct question from the user, since dynamic host volume creation is gated by
namespace ACL capabilities (`host-volume-create`, `host-volume-register`,
`host-volume-write`, `host-volume-delete`, `host-volume-read`) if the caller's
token isn't a management token.

- `nomad-infrastructure/ansible/playbooks/nomad_acl_bootstrap.yaml` bootstraps
  the Nomad ACL system and saves the result to
  `ansible/tokens/nomad-bootstrap-token-output.txt`. That token's `Type` is
  `management`, `Global = true`.
- `nomad-infrastructure/ansible/set-cluster-env.sh` — the script this project's
  own `deploy/nomad/README.md` already assumes gets sourced before any
  `nomad job run`/`consul config write` — exports exactly that bootstrap token
  as `NOMAD_TOKEN`.
- Per Nomad's ACL model, a `management`-type token bypasses policy/capability
  checks entirely; it implicitly has every capability, including all
  `host-volume-*` ones, on every namespace.
- Also confirmed while in there: `nomad_binary_version: "2.0.4"` (well above the
  v1.8 minimum for dynamic host volumes), and the client stanza in
  `nomad.hcl.j2` sets no `host_volume_plugin_dir`/`host_volumes_dir` overrides —
  so Nomad computes the defaults from `data_dir = /opt/nomad/data`
  (`/opt/nomad/data/host_volume_plugins`, `/opt/nomad/data/host_volumes`)
  automatically. The `mkdir` plugin is compiled into the `nomad` binary itself —
  nothing to install, no plugin directory to populate.

**Conclusion: no change needed to `nomad-infrastructure`.** No Ansible role
edit, no client config change, no new ACL policy, no re-provisioning or client
restart — as long as `set-cluster-env.sh`'s bootstrap/management token keeps
being the one used to run `nomad volume create` and `nomad job run`, which is
already this project's documented workflow.

**Not required, but worth knowing:** if a scoped (non-management) token/policy
is ever introduced for this workflow — e.g. a less-trusted CI credential — it
would need `host-volume-create` added to its namespace capabilities (that
capability implicitly grants `host-volume-read` too).

## Revised implementation plan

1. **Volume spec** — new file, e.g. `deploy/nomad/volumes/database-data.hcl`:

   ```hcl
   name      = "movie-catalog-database-data"
   type      = "host"
   plugin_id = "mkdir"

   capacity_min = "1GiB"
   capacity_max = "10GiB"

   capability {
     access_mode     = "single-node-writer"
     attachment_mode = "file-system"
   }
   ```

   No `parameters {}` block — see the permissions spike above.

2. **Create it once per environment** (operational step, like applying
   `service-defaults`/`intentions` for the mesh variants):

   ```bash
   nomad volume create deploy/nomad/volumes/database-data.hcl
   ```

   This pins the volume — and therefore the `database` group in every
   variant — to whichever client it lands on.

3. **Add `volume`/`volume_mount` to the `database` group** in all four job
   specs (identical stanza in each):

   ```hcl
   group "database" {
     volume "data" {
       type   = "host"
       source = "movie-catalog-database-data"
       sticky = true
     }

     task "database" {
       volume_mount {
         volume      = "data"
         destination = "/var/lib/postgresql/data"
       }
     }
   }
   ```

4. ~~Handle Postgres data-dir permissions~~ — resolved by the spike above, no
   extra work needed.

5. **Update docs**: new "`volume` block" section in
   `deploy/nomad/JOB-SPEC-GUIDE.md`; add the one-time `nomad volume create` step
   to `deploy/nomad/README.md` prerequisites (+ a `nomad volume delete` note
   under cleanup); correct the now-stale "no volumes declared... loses data on
   restart" line in `docs/design.md`'s Known Gotchas.

6. **Verify on the real cluster** (the step that actually matters — the local
   spike only de-risked it): deploy, seed, add a movie, `nomad job stop` (no
   `-purge`), `nomad job run` again, confirm the movie is still there.

## Implementation status (2026-08-04)

Steps 1–5 are done: `deploy/nomad/volumes/database-data.hcl` exists, all four
job specs have the `volume`/`volume_mount` stanza, and the docs listed in step 5
are updated. All four `.nomad.hcl` files pass `nomad job validate`.

Step 6 was run — but against a local single-node Nomad v2.0.4 dev agent (a
pre-existing local test agent on this machine, not the real
`nomad-infrastructure`-provisioned cluster), as a stand-in since that's what
was reachable from this session:

1. `nomad volume create deploy/nomad/volumes/database-data.hcl` — succeeded,
   plugin `mkdir`.
2. `nomad job run deploy/nomad/01-nomad-native-discovery.nomad.hcl` — database
   alloc came up healthy with `Host Volumes: data` shown in `nomad alloc
   status`.
3. Wrote a marker row into Postgres via `nomad alloc exec -task database
   <alloc> psql ...`.
4. `nomad job stop` then `nomad job run` again — new alloc ID, same client
   (volume-pinned as expected).
5. Queried the marker row on the new alloc — present. Confirms the fix works
   end to end, not just "looks right on paper."
6. Cleaned up the marker table afterward; left the (pre-existing, unrelated)
   local job running on the new job version rather than tearing down state
   that predated this session.

## Real-cluster verification (2026-08-04)

Confirmed on the actual `nomad-infrastructure`-provisioned Multipass cluster,
not just the local dev agent used for the spike above: purged the prior job,
deployed `01-nomad-native-discovery.nomad.hcl` fresh (after refreshing all
three images on every client via `deploy/nomad/scripts/push-images.sh` — see
`2026-08-04-automatic-database-seeding.md`'s push-images follow-up), and the
`database` group's dynamic host volume held up under real restart/reschedule
on real Linux clients. User confirmed testing successful.

All work from this note (volume spec, job spec changes, docs) is committed —
squashed into `8105f93 Add dynamic host volume` on `refactor`.

## Open follow-ups

- All four variants got the volume change together, in one pass — no
  technical reason emerged to phase it, since the `database` group's shape is
  otherwise identical across all four (see the comparison table in
  `JOB-SPEC-GUIDE.md`).
