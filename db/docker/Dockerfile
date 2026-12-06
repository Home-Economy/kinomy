FROM postgres:17-bookworm AS base
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      postgresql-17-cron postgresql-17-pgtap libtap-parser-sourcehandler-pgtap-perl \
 && rm -rf /var/lib/apt/lists/*

# Production: no init script. Migrations create the roles, and the migration
# runner sets kinomy_api's password from KINOMY_API_PASSWORD.
FROM base AS prod

# Development (default): dev passwords and the test database.
FROM base AS dev
COPY init.sql /docker-entrypoint-initdb.d/00-init.sql
