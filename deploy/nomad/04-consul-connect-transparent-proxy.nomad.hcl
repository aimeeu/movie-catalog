# Movie Catalog — Consul service mesh, transparent proxy variant.
#
# Same mesh as 03-consul-connect-upstreams.nomad.hcl (network.mode = "bridge",
# Connect sidecars), but callers reach their upstream via Consul's
# transparent_proxy instead of an explicit `upstreams` block: backend and
# frontend call the plain virtual-IP DNS name of their upstream
# (<service>.virtual.global) and the Envoy sidecar intercepts the connection
# via iptables rules installed by the consul-cni CNI plugin, rather than the
# app calling a fixed 127.0.0.1:<port>.
#
# Requires: service-defaults + intentions applied first (see
# deploy/nomad/service-defaults/ and deploy/nomad/intentions/) — same config
# entries as the explicit-upstreams variant, no new ones needed if that job
# already ran once. Also requires consul-cni installed on the Nomad clients
# (already true on this cluster — confirmed via
# plugins.cni.version.consul-cni in `nomad node status -verbose`).
#
# Run:
#   consul config write deploy/nomad/service-defaults/database.hcl
#   consul config write deploy/nomad/service-defaults/backend.hcl
#   consul config write deploy/nomad/service-defaults/frontend.hcl
#   consul config write deploy/nomad/intentions/database.hcl
#   consul config write deploy/nomad/intentions/backend.hcl
#   nomad job run deploy/nomad/04-consul-connect-transparent-proxy.nomad.hcl

variable "frontend_port" {
  description = "Static host port the frontend listens on."
  type        = number
  default     = 8083
}

job "movie-catalog-mesh-tproxy" {

  group "database" {
    count          = 1
    shutdown_delay = "10s"

    network {
      mode = "bridge"
    }

    volume "data" {
      type   = "host"
      source = "movie-catalog-database-data"
      sticky = true
    }

    service {
      name     = "movie-catalog-database"
      port     = "5432"
      provider = "consul"

      # No outbound calls of its own, so a plain sidecar (not
      # transparent_proxy) is enough — matches the reference repo's own
      # database group in its transparent-proxy job.
      connect {
        sidecar_service {}
      }
    }

    task "database" {
      driver = "docker"

      config {
        image = "movie-catalog-database:v1"
      }

      env {
        POSTGRES_USER     = "movie_catalog"
        POSTGRES_PASSWORD = "movie_catalog"
        POSTGRES_DB       = "movie_catalog"
      }

      volume_mount {
        volume      = "data"
        destination = "/var/lib/postgresql/data"
      }

      resources {
        cpu    = 300
        memory = 256
      }
    }
  }

  group "backend" {
    count          = 1
    shutdown_delay = "10s"

    network {
      mode = "bridge"
    }

    service {
      name     = "movie-catalog-backend"
      port     = "5000"
      provider = "consul"

      connect {
        sidecar_service {
          proxy {
            transparent_proxy {}
          }
        }
      }

      check {
        type     = "http"
        path     = "/healthz"
        interval = "10s"
        timeout  = "3s"
        expose   = true
      }
    }

    task "backend" {
      driver = "docker"

      config {
        image = "movie-catalog-backend:v1"
      }

      env {
        SECRET_KEY   = "dev-backend-secret"
        APP_CONFIG   = "movie_catalog_backend.config.ProductionConfig"
        DATABASE_URL = "postgresql+psycopg://movie_catalog:movie_catalog@movie-catalog-database.virtual.global:5432/movie_catalog"
      }

      # DATABASE_URL is a static string here, so this task won't crash on
      # boot if `database`/its sidecar aren't ready yet — but its first DB
      # query/health check will fail until the transparent-proxy redirect is
      # actually routable. mode = "delay" keeps retrying indefinitely
      # instead of giving up after Nomad's default 2 attempts / 30m — see
      # JOB-SPEC-GUIDE.md.
      restart {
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

    # Ephemeral, poststart: runs `flask seed-db` once `backend`'s main task
    # is up, then exits — no separate `nomad alloc exec` step needed.
    # Idempotent (skips if an "admin" user already exists), so safe on every
    # future alloc restart/reschedule, not just the first deploy. See
    # JOB-SPEC-GUIDE.md and the `backend` task's restart block above for why
    # this needs its own `restart` override too. No `connect {}` of its own
    # needed — the transparent-proxy iptables redirect rules apply at the
    # alloc's shared bridge network namespace, not per-task, so this task
    # gets the same outbound interception as the `backend` task in this alloc.
    #
    # env duplicated from the `backend` task above — Nomad HCL2 has no
    # `locals {}` to share it; keep both in sync if either changes.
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

      env {
        SECRET_KEY   = "dev-backend-secret"
        APP_CONFIG   = "movie_catalog_backend.config.ProductionConfig"
        DATABASE_URL = "postgresql+psycopg://movie_catalog:movie_catalog@movie-catalog-database.virtual.global:5432/movie_catalog"
      }

      # Optional: if an operator has pre-set a deterministic admin password
      # with `nomad var put nomad/jobs/movie-catalog-mesh-tproxy/backend/seed
      # admin_password=...`, use it instead of letting seed_data.py generate
      # a random one. nomadVarExists avoids nomadVar's blocking-wait
      # behavior when the variable hasn't been created — renders empty (no
      # SEED_ADMIN_PASSWORD line) if it's absent, so the random-password
      # fallback in seed_data.py still applies by default. See
      # JOB-SPEC-GUIDE.md.
      template {
        data        = <<EOH
{{ if nomadVarExists "nomad/jobs/movie-catalog-mesh-tproxy/backend/seed" }}
{{ with nomadVar "nomad/jobs/movie-catalog-mesh-tproxy/backend/seed" }}
SEED_ADMIN_PASSWORD = "{{ .admin_password }}"
{{ end }}
{{ end }}
EOH
        destination = "local/seed-password-env.txt"
        env         = true
      }

      restart {
        attempts = 3
        delay    = "10s"
        interval = "2m"
        mode     = "delay"
      }

      resources {
        cpu    = 100
        memory = 128
      }
    }
  }

  group "frontend" {
    count          = 1
    shutdown_delay = "10s"

    network {
      mode = "bridge"

      port "http" {
        static = var.frontend_port
        to     = 5000
      }
    }

    service {
      name     = "movie-catalog-frontend"
      port     = "5000"
      provider = "consul"

      connect {
        sidecar_service {
          proxy {
            transparent_proxy {}
          }
        }
      }

      check {
        type     = "http"
        path     = "/healthz"
        interval = "10s"
        timeout  = "3s"
        expose   = true
      }
    }

    task "frontend" {
      driver = "docker"

      config {
        image = "movie-catalog-frontend:v1"
      }

      env {
        SECRET_KEY      = "dev-frontend-secret"
        APP_CONFIG      = "movie_catalog_frontend.config.ProductionConfig"
        BACKEND_API_URL = "http://movie-catalog-backend.virtual.global:5000"
      }

      # Same reasoning as `backend`'s restart block above, one hop further
      # down the chain.
      restart {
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
  }
}
