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

    network {
      port "db" {
        to = 5432
      }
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

      resources {
        cpu    = 300
        memory = 256
      }
    }
  }

  group "backend" {
    count = 1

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

      resources {
        cpu    = 200
        memory = 256
      }
    }
  }

  group "frontend" {
    count = 1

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

      resources {
        cpu    = 200
        memory = 256
      }
    }
  }
}
