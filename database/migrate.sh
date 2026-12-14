#!/usr/bin/env bash
# Usage: ./migrate.sh [dbname]   (connection via PGHOST, PGUSER, PGPASSWORD...)
set -euo pipefail
cd "$(dirname "$0")"
export PGDATABASE="${1:-${PGDATABASE:-demandly}}"
q() { psql -X -q -v ON_ERROR_STOP=1 "$@"; }
q -c "CREATE TABLE IF NOT EXISTS schema_migrations (name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())"
for f in 001_phase1.sql migrations/*.sql; do
  n="$(basename "$f")"
  if [ -z "$(q -tA -c "SELECT 1 FROM schema_migrations WHERE name='$n'")" ]; then
    echo "applying $n"
    q -f "$f"
    q -c "INSERT INTO schema_migrations(name) VALUES ('$n')"
  fi
done
