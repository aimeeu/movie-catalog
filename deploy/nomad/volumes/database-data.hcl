# Dynamic host volume for the `database` group's Postgres data directory —
# shared by all four job spec variants (identical `database` group shape in
# each). Create once per environment, before running any variant for the
# first time:
#
#   nomad volume create deploy/nomad/volumes/database-data.hcl
#
# This pins the `database` group to whichever client the volume lands on —
# see deploy/nomad/JOB-SPEC-GUIDE.md for why that's an acceptable tradeoff
# here. No `parameters {}` override for the built-in "mkdir" plugin's
# uid/gid/mode is needed — see the permissions spike in
# _context/wiki/2026-08-04-database-persistence-host-volumes-plan.md.

name      = "movie-catalog-database-data"
type      = "host"
plugin_id = "mkdir"

capacity_min = "1GiB"
capacity_max = "10GiB"

capability {
  access_mode     = "single-node-writer"
  attachment_mode = "file-system"
}
