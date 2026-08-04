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

      resources {
        cpu    = 200
        memory = 256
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

      resources {
        cpu    = 200
        memory = 256
      }
    }
  }
}
