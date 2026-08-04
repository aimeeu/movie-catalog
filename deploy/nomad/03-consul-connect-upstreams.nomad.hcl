# Movie Catalog — Consul service mesh, explicit upstreams variant.
#
# database <- backend <- frontend, each hop going through an Envoy Connect
# sidecar. backend is both a callee (of frontend) and a caller (of
# database), so it declares an upstream for its own outbound call while
# still serving inbound via the same sidecar. Each caller reaches its
# upstream at a fixed 127.0.0.1:<local_bind_port> — no service discovery
# lookup needed once the upstream is wired.
#
# Requires: service-defaults + intentions applied first (see
# deploy/nomad/service-defaults/ and deploy/nomad/intentions/).
#
# Run:
#   consul config write deploy/nomad/service-defaults/database.hcl
#   consul config write deploy/nomad/service-defaults/backend.hcl
#   consul config write deploy/nomad/service-defaults/frontend.hcl
#   consul config write deploy/nomad/intentions/database.hcl
#   consul config write deploy/nomad/intentions/backend.hcl
#   nomad job run deploy/nomad/03-consul-connect-upstreams.nomad.hcl

variable "frontend_port" {
  description = "Static host port the frontend listens on."
  type        = number
  default     = 8082
}

job "movie-catalog-mesh-upstreams" {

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
            upstreams {
              destination_name = "movie-catalog-database"
              local_bind_port  = 5432
            }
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
        DATABASE_URL = "postgresql+psycopg://movie_catalog:movie_catalog@127.0.0.1:5432/movie_catalog"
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
            upstreams {
              destination_name = "movie-catalog-backend"
              local_bind_port  = 5001
            }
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
        BACKEND_API_URL = "http://127.0.0.1:5001"
      }

      resources {
        cpu    = 200
        memory = 256
      }
    }
  }
}
