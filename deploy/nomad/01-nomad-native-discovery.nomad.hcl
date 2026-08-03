# Movie Catalog — Nomad native service discovery (no Consul dependency).
#
# database <- backend <- frontend, each finding its upstream via the
# `nomadService` template function rather than Consul.
#
# Run:
#   nomad job run deploy/nomad/01-nomad-native-discovery.nomad.hcl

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
        static = 8080
        to     = 5000
      }
    }

    service {
      name     = "movie-catalog-frontend"
      provider = "nomad"
      port     = "http"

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
