FROM postgres:16-alpine

HEALTHCHECK --interval=5s --timeout=3s --retries=5 \
    CMD pg_isready -U "$POSTGRES_USER" -d "$POSTGRES_DB"
