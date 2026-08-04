# Movie Catalog — Nomad native service discovery (no Consul dependency).
#
# database <- backend <- frontend, each finding its upstream via the
# `nomadService` template function rather than Consul.
#
# Run:
#   nomad job run deploy/nomad/01-nomad-native-discovery.nomad.hcl

variable "deployment_platform" {
  description = "Set to \"aws\" so frontend's service entry registers the EC2 public hostname (externally reachable) instead of the private IP. Defaults to \"generic\", correct for Multipass/bare metal (attr.unique.network.ip-address is already directly reachable) and for AWS internal-only access — but not externally reachable on AWS unless set to \"aws\"."
  default     = "generic"
}

variable "frontend_port" {
  description = "Static host port the frontend listens on."
  type        = number
  default     = 8080
}

job "movie-catalog-nomad-sd" {

  group "database" {
    count = 1
    shutdown_delay = "10s"
    
    network {
      port "db" {
        to = 5432
      }
    }

    volume "data" {
      type   = "host"
      source = "movie-catalog-database-data"
      sticky = true
    }

    service {
      name     = "movie-catalog-database"
      provider = "nomad"
      port     = "db"
      address  = attr.unique.network.ip-address

      check {
        type     = "tcp"
        interval = "10s"
        timeout  = "3s"
      }
    }

    task "database" {
      driver = "docker"

      config {
        image = "movie-catalog-database:v1"
        ports = ["db"]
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
    count = 1
    shutdown_delay = "5s"

    network {
      port "http" {
        to = 5000
      }
    }

    service {
      name     = "movie-catalog-backend"
      provider = "nomad"
      port     = "http"
      address  = attr.unique.network.ip-address

      check {
        type     = "http"
        path     = "/healthz"
        interval = "10s"
        timeout  = "3s"
      }
    }

    task "backend" {
      driver = "docker"

      config {
        image = "movie-catalog-backend:v1"
        ports = ["http"]
      }

      env {
        SECRET_KEY = "dev-backend-secret"
        APP_CONFIG = "movie_catalog_backend.config.ProductionConfig"
      }

      template {
        data        = <<EOH
{{ range nomadService "movie-catalog-database" }}
DATABASE_URL = "postgresql+psycopg://movie_catalog:movie_catalog@{{ .Address }}:{{ .Port }}/movie_catalog"
{{ end }}
EOH
        destination = "local/env.txt"
        env         = true
      }

      # Cold-start race: on a fresh deploy, this task can start (and this
      # template can render empty) before `database` finishes initializing
      # Postgres and passing its health check — Nomad has no depends_on
      # ordering between groups. mode = "delay" means a crash here never
      # permanently fails the alloc; it just keeps retrying every interval
      # until database is ready, instead of giving up after Nomad's default
      # 2 attempts / 30m (which requires a manual `nomad job run` to recover
      # from — see JOB-SPEC-GUIDE.md).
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
    # `flask seed-db` is idempotent (skips if an "admin" user already
    # exists), so this is safe to let run again on every future alloc
    # restart/reschedule, not just the first deploy. Lifecycle hooks only
    # coordinate tasks within the same group (not across `database`/
    # `backend`), and this needs the `flask` CLI, which only exists in the
    # backend image — see JOB-SPEC-GUIDE.md.
    #
    # env/template duplicated from the `backend` task above — Nomad HCL2 has
    # no `locals {}` to share them; keep both in sync if either changes.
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
        SECRET_KEY = "dev-backend-secret"
        APP_CONFIG = "movie_catalog_backend.config.ProductionConfig"
      }

      template {
        data        = <<EOH
{{ range nomadService "movie-catalog-database" }}
DATABASE_URL = "postgresql+psycopg://movie_catalog:movie_catalog@{{ .Address }}:{{ .Port }}/movie_catalog"
{{ end }}
EOH
        destination = "local/env.txt"
        env         = true
      }

      # Optional: if an operator has pre-set a deterministic admin password
      # with `nomad var put nomad/jobs/movie-catalog-nomad-sd/backend/seed
      # admin_password=...`, use it instead of letting seed_data.py generate
      # a random one. nomadVarExists avoids nomadVar's blocking-wait
      # behavior when the variable hasn't been created — renders empty (no
      # SEED_ADMIN_PASSWORD line) if it's absent, so the random-password
      # fallback in seed_data.py still applies by default. See
      # JOB-SPEC-GUIDE.md.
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
    count = 1
    shutdown_delay = "5s"

    network {
      port "http" {
        static = var.frontend_port
        to     = 5000
      }
    }

    service {
      name     = "movie-catalog-frontend"
      provider = "nomad"
      port     = "http"
      address  = var.deployment_platform == "aws" ? attr.unique.platform.aws.public-hostname : attr.unique.network.ip-address

      check {
        type     = "http"
        path     = "/healthz"
        interval = "10s"
        timeout  = "3s"
      }
    }

    task "frontend" {
      driver = "docker"

      config {
        image = "movie-catalog-frontend:v1"
        ports = ["http"]
      }

      env {
        SECRET_KEY = "dev-frontend-secret"
        APP_CONFIG = "movie_catalog_frontend.config.ProductionConfig"
      }

      template {
        data        = <<EOH
{{ range nomadService "movie-catalog-backend" }}
BACKEND_API_URL = "http://{{ .Address }}:{{ .Port }}"
{{ end }}
EOH
        destination = "local/env.txt"
        env         = true
      }

      # Same cold-start race as `backend`'s restart block above, one hop
      # further down the chain (frontend depends on backend the same way
      # backend depends on database).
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
