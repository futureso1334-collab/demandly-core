# Demandly database (PostgreSQL 15+)

**Execution status: not verified in this environment.** The source package was statically
reviewed and hardened, but no `psql`, PostgreSQL server, Docker or Podman executable was
available in the editing environment. Do not treat the migrations or tests as executed.
Run the full suite on a disposable PostgreSQL 15/16 instance before deployment.

```bash
# Requires PostgreSQL client/server tools and a role with CREATEDB + CREATEROLE.
./run_all.sh

# Apply to an existing database; run as the schema/migration owner.
./migrate.sh demandly

# Development seed only; fresh database only.
psql -d demandly -v ON_ERROR_STOP=1 -f seed/seed.sql
```

`run_all.sh` now stops on the first failed SQL test and exits non-zero. It runs 001–014,
loads the seed, executes SQL tests 01, 02, 03, 05, 06 and 07, and then runs the
multi-session test 04. Test 07 prints an `EXPLAIN (ANALYZE, BUFFERS)` plan for a
250,000-row generated keyset-pagination probe. It is a planner smoke test, not a
substitute for capturing plans against production-shaped Demandly tables.

## Migration map

**Numbering note:** Migration `015` is an intentional gap; no source, migration, or dependency references it. Migration `016` is intentionally retained as-is. Do not create or rename a migration to fill the gap.


| Migration | Contents |
|---|---|
| `001_phase1.sql` | Core users, brands, retailers, products, units, stock movements, sales, settlements, wallet ledger |
| `002_enums.sql` | Partner/rider/customer roles and additional stock/ledger enum values |
| `003_global_auth.sql` | Currency/country, settings, feature flags, uploads, OTP, sessions, notifications, idempotency |
| `004_catalog_network.sql` | Catalog extensions, hubs, KYC, orders, pricing, movements, returns |
| `005_stock_functions.sql` | Batch/QR, dispatch, receive, transfer, return and FIFO functions |
| `006_money_orders.sql` | Sale splits, promotions, reversals, collections, settlement, order functions |
| `007_modules.sql` | Router, demand, risk, passport, discovery, trust, finance, partner, admin, integrations, analytics |
| `008_security.sql` | Append-only guards, FK indexes, application roles and grants |
| `009_settlement_enums.sql` | Expired settlement and refund entry enum values |
| `010_settlement_safety.sql` | One open retailer settlement, expiry, payment records and refunds |
| `011_hardening.sql` | Transactional per-kind wallet balance snapshots, reconciliation, numeric-safe sale splits, OTP null fix, lock-order fixes, claim ownership/actor checks, bounded cleanup and settings permissions |
| `012_concurrent_indexes.sql` | Online indexes for keyset feeds, stock lookup and bounded cleanup jobs; intentionally not transactional |

Never edit an applied migration. Add a new numbered migration. `012` intentionally uses
`CREATE INDEX CONCURRENTLY` outside a transaction. If interrupted, inspect `pg_index`
for invalid indexes, drop invalid remnants with `DROP INDEX CONCURRENTLY`, then retry.

## Money and stock invariants

- Money is integer paise; rates are basis points. No floating-point money arithmetic.
- `wallet_entries` is the immutable source of truth. `wallet_balance_accounts` is a
  transactionally maintained per-party/per-currency/per-kind snapshot.
- `wallet_balances` preserves the established four-column read contract:
  `party, party_id, balance_paise, currency_code`.
- Reconcile snapshots with `SELECT * FROM wallet_balance_reconciliation
  WHERE difference_paise <> 0;` or fail fast with
  `SELECT assert_wallet_balances_reconciled();`.
- Never update/delete/truncate ledger, sale or stock movement history. Correct money
  with compensating entries and stock with explicit movements.
- All wallet entries, their balance snapshots and sale/settlement state changes commit
  or roll back in one database transaction.
- Do not call payment/KYC/messaging/storage providers while holding a database
  transaction. Write an outbox row, commit, then call the provider.

## Keyset query examples

See [`queries/keyset_examples.sql`](queries/keyset_examples.sql) for retailer sales, stock,
batch and outbox worker patterns. Always include a unique cursor tiebreaker; use
`FOR UPDATE SKIP LOCKED` only inside a short worker transaction.

## Operational jobs

- Expire retailer settlements: `SELECT expire_settlements();` (up to 1,000 per run).
- Cleanup: `SELECT cleanup_demandly(1000);` repeatedly until counts are zero. It removes
  expired OTP challenges, expired/revoked sessions, sent outbox records, processed
  webhook inbox records and completed idempotency records after retention windows.
- Reconcile wallet snapshots: `SELECT assert_wallet_balances_reconciled();` and alert
  on any row from `wallet_balance_reconciliation`.
- Run the SQL in `ops/monitoring.sql` for drift, backlog, lock, vacuum and WAL checks.
- Configure WAL archiving and base backups using `ops/postgresql-pitr.example.conf`
  and `ops/backup_pitr.sh`; perform isolated recovery drills with `ops/restore_drill.sh`.
  PITR is not operational until the WAL archive is durable and continuous.

## Scale and deployment

See [`SCALING.md`](SCALING.md) for Stage 1/2/3 signals, partitioning, replicas,
archiving, sharding, PgBouncer transaction pooling, timeouts, autovacuum and
zero-downtime migration rules.

## Known limitations

- The app must derive actor/tenant IDs from the authenticated server-side session.
  Never accept `brand_id`, `retailer_id`, `customer_id`, `p_actor` or role IDs directly
  from an untrusted client. Existing function signatures do not encode every caller's
  authenticated identity; see `HANDOFF.md`.
- The current product schema does not model customer order refunds, tax/e-invoice
  provider submission, gateway signature verification, KYC provider calls or external
  payout completion. Those remain backend adapter responsibilities.
- The stock, money and settlement concurrency tests are not proven until
  `./run_all.sh` succeeds on supported PostgreSQL versions.
