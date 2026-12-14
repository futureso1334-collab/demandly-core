#!/usr/bin/env bash
# One-shot: apply /database migrations as the owner, then create the API login role inside demandly_app.
set -euo pipefail
export PGHOST=db PGUSER="$POSTGRES_USER" PGPASSWORD="$POSTGRES_PASSWORD" PGDATABASE="$POSTGRES_DB"
bash /database/migrate.sh "$PGDATABASE"
psql -X -v ON_ERROR_STOP=1 -v pw="$API_DB_PASSWORD" <<'SQL'
SELECT format('CREATE ROLE demandly_api LOGIN PASSWORD %L', :'pw')
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'demandly_api') \gexec
SELECT format('ALTER ROLE demandly_api PASSWORD %L', :'pw') \gexec
GRANT demandly_app TO demandly_api;
SQL
echo "migrations applied; role demandly_api ready"
