#!/usr/bin/env bash
# Usage: ./migrate.sh [dbname]   (connection via PGHOST, PGUSER, PGPASSWORD...)
set -euo pipefail
cd "$(dirname "$0")"

export PGDATABASE="${1:-${PGDATABASE:-demandly}}"

q() { psql -X -q -v ON_ERROR_STOP=1 "$@"; }

# CI / plain-Postgres only: stub Supabase auth schema + users so migrations
# that join auth.users (017+) can run. On real Supabase these already exist,
# so the blocks below are skipped and need no elevated permissions.
q -c "DO \$\$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_namespace WHERE nspname='auth') THEN
    CREATE SCHEMA auth;
    CREATE TABLE auth.users (
      id uuid PRIMARY KEY,
      phone text,
      phone_confirmed_at timestamptz,
      email text,
      email_confirmed_at timestamptz,
      deleted_at timestamptz
    );
  END IF;
END \$\$;"

# CI / plain-Postgres only: create app roles used by GRANT statements.
# No-op on Supabase where these roles already exist.
q -c "DO \$\$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='demandly_api') THEN CREATE ROLE demandly_api NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='demandly_app') THEN CREATE ROLE demandly_app NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='demandly_kyc') THEN CREATE ROLE demandly_kyc NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='demandly_readonly') THEN CREATE ROLE demandly_readonly NOLOGIN; END IF;
END \$\$;"

q -c "CREATE TABLE IF NOT EXISTS schema_migrations (name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())"

for f in 001_phase1.sql migrations/*.sql; do
  n="$(basename "$f")"
  if [ -z "$(q -tA -c "SELECT 1 FROM schema_migrations WHERE name='$n'")" ]; then
    echo "applying $n"
    q -f "$f"
    q -c "INSERT INTO schema_migrations(name) VALUES ('$n')"
  fi
done
