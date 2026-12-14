# Demandly scaling plan

## Stage 1 — up to 1,000 users

Keep one PostgreSQL primary. Keep the ledger append-only and all money in integer paise.
Use the `wallet_balance_accounts` transactional snapshot; run
`SELECT assert_wallet_balances_reconciled()` on a schedule and alert on any row from
`ops/monitoring.sql`. Use keyset pagination for feeds (`(created_at, id)` or
`(sold_at, id)` cursors), never OFFSET pagination on growing tables.

Baseline signals to record weekly:
- p50/p95/p99 API query latency and database CPU / I/O;
- `pg_stat_statements` calls, mean/max execution time and rows;
- active connections vs pool size, lock waits, deadlocks;
- table/index sizes, dead tuples, autovacuum lag;
- WAL generation, archive age, backup duration and restore duration;
- outbox oldest due age and queue depth.

The 012 indexes target the observed SQL access paths: retailer sales keyset pages,
retailer/batch stock scans, wallet account lookups, expiry cleanup, and due outbox
jobs. Confirm with `EXPLAIN (ANALYZE, BUFFERS)` using production-shaped data before
adding more indexes. Indexes add write and vacuum cost.

## Stage 2 — up to 100,000 users

Still prefer a single primary unless measured saturation justifies separation.
- Pool connections with PgBouncer transaction mode; size the pool from measured
  concurrency, not user count. No session state across transactions.
- Keep statement timeout around 15s, lock timeout around 3s and idle transaction
  timeout around 30s as initial guardrails; tune for real request SLAs.
- Run `cleanup_demandly(1000)` repeatedly from a scheduler until it returns zeros.
  It removes expired OTPs, expired/revoked sessions, sent outbox rows, processed
  webhook inbox rows and completed idempotency records older than their retention.
  Do not purge unprocessed outbox/webhook work.
- Tune per-table autovacuum from observed dead tuples and churn. Avoid global aggressive
  settings. Keep ANALYZE current after bulk loads.
- Use short transactions. Never hold database locks while calling a payment, KYC,
  messaging or storage provider. Persist an outbox row, commit, then call the provider.
- Consider partitioning only after a table's vacuum/index maintenance or retention
  window is demonstrably expensive. Keep current logical keys and unique constraints
  valid across partitions before migration.

Trigger to evaluate read replicas: sustained read workload causes primary CPU or I/O
to exceed 65–70% during normal peaks for 2+ weeks, or read p95 breaches its SLO while
write latency remains healthy. Replicas are for explicitly stale-tolerant reads;
wallet, stock availability, order completion and settlement decisions stay on primary.

## Stage 3 — up to 10,000,000 users

Do not partition pre-emptively. First capture table growth, write rates, vacuum lag,
index size, WAL volume, query plans and restore time.

### Partitioning

Evaluate time-based RANGE partitioning for:
- `stock_movements` by `created_at`;
- `sales` by `sold_at`;
- `wallet_entries` by `created_at`.

Measured triggers: a hot table exceeds roughly 100–200 GB, routine vacuum/index
maintenance exceeds the maintenance window, retention deletes cause sustained
bloat, or partition pruning can be shown to improve the top expensive queries.
Before partitioning, redesign uniqueness: PostgreSQL partitioned unique constraints
must include the partition key. Preserve global idempotency (`client_sale_id`,
payment IDs, QR uniqueness) with small unpartitioned identity/registry tables or
a deliberate composite key. Do not weaken financial deduplication to obtain partitioning.

### Read replicas

Add replicas when Stage 2 thresholds are sustained and replica lag can be monitored.
Define per-query staleness budgets. Never use a lagging replica to decide if a unit is
available, whether a payment is duplicate, what a wallet balance is, or how much a
brand can withdraw.

### Archiving

Archive immutable movement, sale and ledger history only after legal/accounting
retention is agreed. Keep a verifiable online index or archive manifest, checksums,
period totals and a tested retrieval process. Never delete ledger entries to reduce
database size. Keep reconciliation proofs and invoice/payment references accessible.

### Sharding

Consider sharding only when a single primary cannot meet write/availability SLOs
after query/index/vacuum/pool tuning and partitioning. Candidate shard key is a
stable tenant/region key, but financial flows cross retailers, brands and platform.
A global payment/idempotency registry and explicit cross-shard settlement protocol
would be required. Do not shard wallet/settlement workflows without an accounting
design, distributed failure model and reconciliation process.

## Operations and migration discipline

- Enable WAL archiving and take regular physical base backups (`ops/backup_pitr.sh`).
  Keep logical dumps as a second recovery path. Monitor `pg_stat_archiver`.
- Run `ops/restore_drill.sh` against a copy of a base backup and a continuous WAL
  archive at least quarterly, and after major PostgreSQL/storage changes.
- Alert on wallet reconciliation drift, lock waits, long transactions, outbox age,
  expired pending settlements, dead tuple growth and WAL archive gaps.
- Use `CREATE INDEX CONCURRENTLY` in standalone migrations (not inside BEGIN/COMMIT).
  If interrupted, inspect and drop invalid indexes concurrently before retrying.
- For schema changes: expand (nullable/additive column or new table), deploy code that
  reads old and new safely, backfill in bounded batches, validate constraints, switch
  reads/writes, then contract in a later release. Never edit an applied migration or
  rename/drop a live object in the same release.
- Set `lock_timeout` for DDL, monitor blockers, and schedule potentially blocking
  constraint validation separately. Use `NOT VALID` then `VALIDATE CONSTRAINT` where
  supported.
- Every production migration must have a tested rollback/forward-repair plan. For
  money/stock tables, prefer forward-only repairs and append compensating ledger rows.
