#!/usr/bin/env bash
# Fresh disposable database: migrate, seed, test, drop. Needs CREATEDB and CREATEROLE.
set -Eeuo pipefail
cd "$(dirname "$0")"
export PGDATABASE="demandly_test_$$"
createdb "$PGDATABASE"
cleanup() {
  dropdb --if-exists "$PGDATABASE"
}
trap cleanup EXIT

./migrate.sh "$PGDATABASE"
psql -X -q -v ON_ERROR_STOP=1 -f seed/seed.sql >/dev/null

for t in tests/0[12356789]_*.sql; do
  [[ -f "$t" ]] || continue
  echo "RUN $t"
  if [[ "$t" == tests/07_explain.sql ]]; then
    if psql -X -v ON_ERROR_STOP=1 -f "$t"; then rc=0; else rc=$?; fi
  else
    if psql -X -q -v ON_ERROR_STOP=1 -f "$t" >/dev/null; then rc=0; else rc=$?; fi
  fi
  if [[ "$rc" -eq 0 ]]; then
    echo "PASS $t"
  else
    echo "FAIL $t (exit $rc)" >&2
    exit "$rc"
  fi
done

echo "RUN tests/04_concurrency.sh"
if bash tests/04_concurrency.sh; then
  echo "PASS tests/04_concurrency.sh"
else
  rc=$?
  echo "FAIL tests/04_concurrency.sh (exit $rc)" >&2
  exit "$rc"
fi
echo "ALL TESTS PASSED"
