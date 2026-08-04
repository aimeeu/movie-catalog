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

      resources {
        cpu    = 200
        memory = 256
      }
    }
  }
}
