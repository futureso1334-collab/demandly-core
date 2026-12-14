#!/bin/bash
# Loads (or resumes loading) the Demandly database and writes backend.env. Safe to run again.
set -euo pipefail
D="$(dirname "$0")"; cd "$D"
read -s -p "Postgres connection URI (Supabase: Connect > Session pooler): " URL; echo
[[ $URL =~ ^postgres(ql)?://([^:]+):(.+)@([^/]+):([0-9]+)/([^?]+) ]] || { echo "That is not a Postgres URI."; exit 1; }
dec() { printf '%b' "${1//%/\\x}"; }
export PGUSER=$(dec "${BASH_REMATCH[2]}") PGPASSWORD=$(dec "${BASH_REMATCH[3]}") PGHOST=${BASH_REMATCH[4]} PGPORT=${BASH_REMATCH[5]} PGSSLMODE=require
DB=${BASH_REMATCH[6]}
q() { psql -X -v ON_ERROR_STOP=1 -d "$DB" "$@"; }

HAS_USERS=$(q -tAc "SELECT to_regclass('public.users') IS NOT NULL")
HAS_MIG=$(q -tAc "SELECT to_regclass('public.schema_migrations') IS NOT NULL")
if [ "$HAS_USERS" = "t" ] && [ "$HAS_MIG" != "t" ]; then
  echo "This database has other tables. Use an empty database or a new project."; exit 1
fi
[ "$HAS_MIG" = "t" ] && echo "Resuming an earlier load."

for try in 1 2 3 4 5; do
  if bash database/migrate.sh "$DB"; then break; fi
  [ "$try" = 5 ] && { echo "Migrations failed 5 times. Check your internet and run this again."; exit 1; }
  echo "Connection problem. Retrying in 10 seconds ($try/5)..."; sleep 10
done

API_PW=$(head -c 30 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 28)
q -c "DO \$\$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='demandly_api') THEN
    CREATE ROLE demandly_api LOGIN PASSWORD '$API_PW' IN ROLE demandly_app;
  ELSE ALTER ROLE demandly_api PASSWORD '$API_PW'; END IF; END \$\$"
if [ "$(q -tAc "SELECT count(*) FROM users WHERE role='admin'")" = "0" ]; then
  read -p "Your phone number (10 digits) for the first admin login: " PH
  [[ $PH =~ ^[0-9]{10}$ ]] || { echo "Enter exactly 10 digits."; exit 1; }
  q -c "INSERT INTO users (phone, name, role) VALUES ('+91$PH', 'Admin', 'admin') ON CONFLICT DO NOTHING"
else
  echo "An admin already exists."
fi
APIUSER=demandly_api; [[ $PGUSER == *.* ]] && APIUSER="demandly_api.${PGUSER#*.}"
cat > backend.env <<EOT
# No NODE_ENV is forced here. Development defaults are applied by the backend
# only when NODE_ENV is unset. Set NODE_ENV=production explicitly in production
# and provide real SMS/payment provider credentials before starting the API.
export PORT=3000 CORS_ORIGINS=http://localhost:8080,http://127.0.0.1:8080
export DATABASE_URL='postgres://$APIUSER:$API_PW@$PGHOST:$PGPORT/$DB?sslmode=require'
export JWT_SECRET='$(head -c 40 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 40)'
export OTP_SECRET='$(head -c 40 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 40)'
EOT
chmod 600 backend.env
echo "DONE. Database loaded. Configure a real SMS gateway and payment provider before production."
