#!/bin/bash
# Production replacement for init.sql: runs once, when the data volume is
# first created. The API logs in as kinomy_api with KINOMY_API_PASSWORD and
# switches to kinomy_user / kinomy_service per request. No test database.
set -euo pipefail
: "${KINOMY_API_PASSWORD:?KINOMY_API_PASSWORD must be set}"
psql -v ON_ERROR_STOP=1 -v pw="$KINOMY_API_PASSWORD" --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<'SQL'
CREATE ROLE kinomy_api LOGIN PASSWORD :'pw' NOINHERIT;
CREATE ROLE kinomy_user NOLOGIN;
CREATE ROLE kinomy_service NOLOGIN;
GRANT kinomy_user, kinomy_service TO kinomy_api;
SQL
