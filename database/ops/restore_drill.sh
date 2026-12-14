#!/usr/bin/env bash
# Isolated PITR restore drill from a physical base backup.
# Run with filesystem permissions to copy/start a PostgreSQL cluster.
set -Eeuo pipefail
: "${BASE_BACKUP_DIR:?Set BASE_BACKUP_DIR to a pg_basebackup -Fp directory}"
: "${PGWAL_ARCHIVE_DIR:?Set PGWAL_ARCHIVE_DIR to the continuous WAL archive}"
: "${PITR_TARGET:?Set PITR_TARGET, e.g. 2026-12-11 03:00:00+00}"
: "${RESTORE_WORK_ROOT:?Set RESTORE_WORK_ROOT}"
command -v pg_ctl >/dev/null
command -v pg_isready >/dev/null
command -v psql >/dev/null
test -f "$BASE_BACKUP_DIR/PG_VERSION"
test -d "$PGWAL_ARCHIVE_DIR"
mkdir -p "$RESTORE_WORK_ROOT"
restore_dir="$(mktemp -d "$RESTORE_WORK_ROOT/pgdata.XXXXXX")"
socket_dir="$(mktemp -d "$RESTORE_WORK_ROOT/socket.XXXXXX")"
cp -a "$BASE_BACKUP_DIR/." "$restore_dir/"
chmod 700 "$restore_dir"
rm -f "$restore_dir/standby.signal"
touch "$restore_dir/recovery.signal"
port="${PITR_DRILL_PORT:-55439}"
# Escape single quotes for PostgreSQL's configuration string literals.
archive_escaped=${PGWAL_ARCHIVE_DIR//\'/\'\'}
target_escaped=${PITR_TARGET//\'/\'\'}
cat >> "$restore_dir/postgresql.auto.conf" <<EOF
restore_command = 'cp -- "$archive_escaped/%f" "%p"'
recovery_target_time = '$target_escaped'
recovery_target_action = 'promote'
hot_standby = on
EOF
pg_ctl -D "$restore_dir" -o "-p $port -k $socket_dir -c listen_addresses=''" -w start
cleanup() {
  pg_ctl -D "$restore_dir" -m fast -w stop || true
}
trap cleanup EXIT
pg_isready -h "$socket_dir" -p "$port"
psql -X -h "$socket_dir" -p "$port" -d postgres -v ON_ERROR_STOP=1 -c \
  "SELECT current_timestamp AS restored_at, pg_is_in_recovery() AS still_replaying;"
psql -X -h "$socket_dir" -p "$port" -d postgres -v ON_ERROR_STOP=1 -c \
  "SELECT to_regclass('public.wallet_entries') IS NOT NULL AS ledger_present,
          to_regclass('public.wallet_balance_accounts') IS NOT NULL AS balances_present;"
echo "PITR restore drill completed. Verify target timestamp, application invariants and row counts."
