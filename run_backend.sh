#!/usr/bin/env bash
# Start Demandly using the existing private backend environment.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT/backend"

ENV_FILE=""
if [ -f "$ROOT/backend.env" ]; then
  ENV_FILE="$ROOT/backend.env"
elif [ -f "$HOME/demandly/backend.env" ]; then
  # Existing user's private env file; kept outside this release archive.
  ENV_FILE="$HOME/demandly/backend.env"
else
  echo "ERROR: backend.env not found. Expected $ROOT/backend.env or $HOME/demandly/backend.env" >&2
  exit 1
fi

set -a
. "$ENV_FILE"
set +a

: "${DATABASE_URL:?DATABASE_URL is missing in backend.env}"
: "${JWT_SECRET:?JWT_SECRET is missing in backend.env}"
: "${OTP_SECRET:?OTP_SECRET is missing in backend.env}"
: "${OPENAI_API_KEY:?OPENAI_API_KEY is missing in backend.env}"

if [ ! -f node_modules/fastify/package.json ] || [ ! -f node_modules/typescript/package.json ]; then
  npm ci
fi
npm run build

# Do not kill an unrelated or older Demandly process. Refuse duplicate bind instead.
if curl -fsS "http://127.0.0.1:${PORT:-3000}/health" >/dev/null 2>&1; then
  echo "A Demandly API already responds on port ${PORT:-3000}; not starting a duplicate." >&2
  exit 1
fi

nohup npm start > "$ROOT/backend.log" 2>&1 &
PID=$!
echo "$PID" > "$ROOT/backend.pid"
for i in $(seq 1 30); do
  if curl -fsS "http://127.0.0.1:${PORT:-3000}/health" >/dev/null 2>&1; then
    echo "Demandly API is running on http://127.0.0.1:${PORT:-3000}"
    echo "Logs: $ROOT/backend.log"
    exit 0
  fi
  if ! kill -0 "$PID" 2>/dev/null; then
    echo "ERROR: backend exited during startup. Last log lines:" >&2
    tail -60 "$ROOT/backend.log" >&2 || true
    exit 1
  fi
  sleep 1
done
echo "ERROR: backend did not become healthy. Last log lines:" >&2
tail -60 "$ROOT/backend.log" >&2 || true
exit 1
