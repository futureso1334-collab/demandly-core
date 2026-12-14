#!/usr/bin/env bash
# Physical base backup for PITR plus a logical safety dump.
# Run as a PostgreSQL replication-capable account; configure WAL archiving separately.
set -Eeuo pipefail
: "${PGDATABASE:?Set PGDATABASE}"
: "${BACKUP_ROOT:?Set BACKUP_ROOT}"
command -v pg_basebackup >/dev/null
command -v pg_dump >/dev/null
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
dest="$BACKUP_ROOT/$PGDATABASE/$stamp"
mkdir -p "$dest"
chmod 700 "$dest"
pg_basebackup -D "$dest/base" -Fp -Xs -P --checkpoint=fast
pg_dump -Fc --no-owner --no-acl "$PGDATABASE" > "$dest/logical.dump"
pg_verifybackup "$dest/base"
sha256sum "$dest/logical.dump" > "$dest/SHA256SUMS"
printf 'Backup complete: %s\n' "$dest"
printf 'PITR requires archive_mode=on and a verified WAL archive covering this base backup.\n'
