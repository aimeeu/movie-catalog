# Movie Catalog — Consul service discovery (catalog + DNS, no service mesh).
#
# database <- backend <- frontend, each finding its upstream via Consul's
# classic DNS name (<service>.service.<datacenter>.<domain>) rather than
# Nomad's own service registry. No sidecar proxies, no bridge networking.
#
# Run:
#   nomad job run deploy/nomad/02-consul-discovery.nomad.hcl

variable "deployment_platform" {
  description = "Set to \"aws\" so frontend's service entry registers the EC2 public hostname (externally reachable) instead of the private IP. Defaults to \"generic\", correct for Multipass/bare metal (attr.unique.network.ip-address is already directly reachable) and for AWS internal-only access — but not externally reachable on AWS unless set to \"aws\"."
  default     = "generic"
}

variable "frontend_port" {
  description = "Static host port the frontend listens on."
  type        = number
  default     = 8081
}

job "movie-catalog-consul-sd" {

  group "database" {
    count          = 1
    shutdown_delay = "10s"

    network {
      port "db" {
        static = 5432
        to     = 5432
      }
      dns {
        servers = ["172.17.0.1"]
      }
    }

    volume "data" {
      type   = "host"
      source = "movie-catalog-database-data"
      sticky = true
    }

    service {
      name     = "movie-catalog-database"
      provider = "consul"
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
    count          = 1
    shutdown_delay = "10s"

    network {
      port "http" {
        static = 5000
        to     = 5000
      }
      dns {
        servers = ["172.17.0.1"]
      }
    }

    service {
      name     = "movie-catalog-backend"
      provider = "consul"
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
        SECRET_KEY   = "dev-backend-secret"
        APP_CONFIG   = "movie_catalog_backend.config.ProductionConfig"
        DATABASE_URL = "postgresql+psycopg://movie_catalog:movie_catalog@movie-catalog-database.service.dc1.global:5432/movie_catalog"
      }

      # DATABASE_URL is a static string here (unlike variant (a)'s template),
      # so this task won't crash on boot if `database` isn't ready yet — but
      # its first DB query/health check will fail until Consul DNS resolves
      # it and Postgres is actually reachable. mode = "delay" keeps retrying
      # indefinitely instead of giving up after Nomad's default 2 attempts /
      # 30m — see JOB-SPEC-GUIDE.md.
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
    # this needs its own `restart` override too.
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
        DATABASE_URL = "postgresql+psycopg://movie_catalog:movie_catalog@movie-catalog-database.service.dc1.global:5432/movie_catalog"
      }

      # Optional: if an operator has pre-set a deterministic admin password
      # with `nomad var put nomad/jobs/movie-catalog-consul-sd/backend/seed
      # admin_password=...`, use it instead of letting seed_data.py generate
      # a random one. nomadVarExists avoids nomadVar's blocking-wait
      # behavior when the variable hasn't been created — renders empty (no
      # SEED_ADMIN_PASSWORD line) if it's absent, so the random-password
      # fallback in seed_data.py still applies by default. See
      # JOB-SPEC-GUIDE.md.
      template {
        data        = <<EOH
{{ if nomadVarExists "nomad/jobs/movie-catalog-consul-sd/backend/seed" }}
{{ with nomadVar "nomad/jobs/movie-catalog-consul-sd/backend/seed" }}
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
      port "http" {
        static = var.frontend_port
        to     = 5000
      }
      dns {
        servers = ["172.17.0.1"]
      }
    }

    service {
      name     = "movie-catalog-frontend"
      provider = "consul"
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
        SECRET_KEY      = "dev-frontend-secret"
        APP_CONFIG      = "movie_catalog_frontend.config.ProductionConfig"
        BACKEND_API_URL = "http://movie-catalog-backend.service.dc1.global:5000"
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
