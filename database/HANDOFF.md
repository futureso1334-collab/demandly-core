# Demandly backend handoff

**Database execution status: not verified.** Migrations 001–012 and tests have been
statically reviewed and updated, but this work environment had no `psql`, PostgreSQL
server, Docker or Podman. No SQL test, migration or `EXPLAIN` was executed here.
Run `./database/run_all.sh` against disposable PostgreSQL 15 and 16 instances before
using this package in staging or production.

## Required deployment order

1. Take a tested backup and verify WAL archiving/PITR before changing production.
2. Apply migrations with the schema owner: `./database/migrate.sh demandly`.
3. Confirm all rows in `schema_migrations` through `012_concurrent_indexes.sql`.
4. Run `SELECT assert_wallet_balances_reconciled();`.
5. Deploy backend code compatible with the function changes below.
6. Schedule `expire_settlements()` and `cleanup_demandly(1000)`.
7. Run `database/ops/monitoring.sql` and configure alerts.
8. Do not use the database until the full suite passes on the target PostgreSQL major version.

## Connection and pooling

- API login role: member of `demandly_app`; KYC review role: `demandly_kyc`;
  BI/monitoring: `demandly_readonly`.
- Run migrations as a role able to create the group roles and objects. `run_all.sh`
  needs `CREATEDB` and `CREATEROLE`.
- Use PgBouncer transaction pooling only. Do not rely on session variables, session
  advisory locks, or temporary objects across transactions.
- Set transaction-local context with `SELECT set_config('app.user_id', $1, true)`.
  Do not use session-level `SET app.user_id`.
- Initial recommended guardrails: `statement_timeout = 15s`,
  `lock_timeout = 3s`, `idle_in_transaction_session_timeout = 30s`. Apply and tune
  through role/database configuration after validating actual API request durations.
- Keep transactions short. Never make an external network call inside a DB transaction.

## Use functions, never direct writes

| Action | Function / interface |
|---|---|
| OTP | `create_otp(phone, hmac)`, `verify_otp(phone, hmac)` |
| Batch + QR | `create_batch(request_id, brand_id, product_id, batch_no, mfg, expiry, qty)` |
| Dispatch / receive | `dispatch_units`, `receive_units` |
| Transfer | `transfer_units`, then `receive_units` (retailer) or `receive_transfer` (hub) |
| Return | `return_units`, `receive_return` |
| Sale | `record_sale`; bundles use `record_bundle_sale`; reversal uses `reverse_sale` |
| Orders | `place_order`, `cancel_order`, `complete_order_sale` |
| Settlement | `create_settlement`, `confirm_settlement`, `complete_refund`, `expire_settlements` |
| Risk | `charge_risk_contribution`, `approve_claim`, `reject_claim` |
| Jobs | `generate_router_suggestions`, `compute_trust_score`, `cleanup_demandly` |
| Invoice sequence | `next_invoice_no` |
| Public passport | `public_passport` |
| Wallet reads | `wallet_balances`; reconcile with `wallet_balance_reconciliation` |

For every function with `p_request`, generate one UUID per user action and reuse it
for retries with exactly identical arguments and array order. A request ID must never
be reused for a different operation or argument set.

## Migration 011 function, behavior and error changes

- `create_otp(phone, hash)`: now `SECURITY DEFINER` with a fixed search path; rejects
  null/blank phone or null hash with `BAD_REQUEST`.
- `verify_otp(phone, hash)`: now `SECURITY DEFINER` with a fixed search path; null
  phone/hash returns `false`; a null hash can no longer pass the three-valued SQL
  comparison and consume an OTP.
- `begin_op` / `end_op`: now `SECURITY DEFINER` with a fixed search path; null operation
  inputs return `BAD_REQUEST`, an impossible missing completion row returns
  `BAD_REQUEST`, and an existing request row is locked while its arguments/result are
  checked. Direct app table access to `operations` is revoked.
- `best_offer(...)`: computes percentage discounts with numeric intermediates and
  explicit floor-to-paise rounding.
- `record_sale(...)`: computes retailer/platform/brand shares using numeric
  intermediates, validates non-negative shares and writes ledger entries. The
  `wallet_entries` insert trigger updates `wallet_balance_accounts` in the same
  transaction.
- `record_bundle_sale(...)`: validates empty input and computes weighted shares with
  numeric intermediates. It no longer pre-locks all units before `record_sale`;
  this preserves the sale advisory-lock → unit-row lock order and removes a
  bundle/counter-sale deadlock cycle.
- `complete_order_sale(...)`: no longer locks unit rows before calling `record_sale`.
  It lets `record_sale` lock each unit before the reservation row, so a counter sale
  either wins cleanly or the order completion succeeds. A supplied proof upload must
  be private and owned by the order's customer; otherwise `BAD_PROOF`. Null sale time
  returns `BAD_REQUEST`. Missing/changed reservations return `ORDER_CHANGED`.
- `allocate_collections(...)`: reads payment/claim/refund credits from the per-kind
  snapshot table, not by summing all wallet history. It still allocates oldest unpaid
  sales first.
- `brand_payable(...)`: reads the brand's currency balance snapshot; collection and
  settlement commitments remain independently accounted.
- `create_settlement(...)`: reads retailer balance snapshots, locks the retailer/brand
  row, and preserves the one-open-retailer-settlement rule. A missing party now
  returns `NOT_AVAILABLE`; invalid amount returns `BAD_AMOUNT`.
- `confirm_settlement(...)`: reads the updated retailer balance snapshot after adding
  the payment. Blank payment IDs return `BAD_REQUEST`; retailer excess continues to
  create one refund/outbox item; payment IDs remain globally unique.
- `expire_settlements()`: processes at most 1,000 due settlements per call with
  `FOR UPDATE SKIP LOCKED`; repeat until it returns zero.
- `approve_claim(...)` and `reject_claim(...)`: require a non-null `p_actor` whose
  user role is `admin`; otherwise `NOT_ALLOWED`.
- New `claims_unit_owner` trigger: claim insert must reference a unit currently
  belonging to that retailer in an eligible stock status; otherwise `NOT_IN_YOUR_STOCK`.
- New `cleanup_demandly(batch_size)`: bounded deletion of expired OTPs, expired/revoked
  sessions, sent outbox records, processed webhook inbox records and completed
  idempotency records beyond retention. Each category is capped per call.

## Wallet snapshot contract

`wallet_balance_accounts` stores one row per party, party ID, currency and ledger kind.
`maintain_wallet_balance()` runs after each wallet entry insert, within that same
transaction. The table is not writable by `demandly_app`.

- Read the established view: `SELECT * FROM wallet_balances WHERE party = $1
  AND party_id = $2 AND currency_code = $3`.
- Reconciliation: `SELECT * FROM wallet_balance_reconciliation
  WHERE difference_paise <> 0`.
- Fail-fast check: `SELECT assert_wallet_balances_reconciled()`.
- Do not use snapshot values as a substitute for immutable ledger history in audit
  exports. The ledger remains authoritative.

## Security and API responsibilities

- `settings` is read-only for `demandly_app`; it cannot change financial caps,
  stock limits or router controls.
- Direct app access to `otp_challenges` and `operations` is revoked; OTP and idempotency
  must go through their fixed-search-path functions.
- KYC secrets remain hidden from the app role; only the KYC role sees vault details.
- The app must derive brand/retailer/customer/actor IDs from authenticated server-side
  claims. The DB cannot prove that a caller-supplied actor UUID is the authenticated
  principal unless the backend binds it to trusted connection context. Never accept
  actor IDs from request bodies.
- Verify gateway signatures in the backend before calling `confirm_settlement`.
  Store gateway order references in `settlements.gateway_ref`.
- Dispatch refund requests from outbox rows using `dedupe_key` as the provider
  idempotency key; call `complete_refund` after the provider outcome.
- `complete_order_sale` validates a supplied proof upload belongs to the customer.
  The backend must still validate the upload contents, MIME type, malware scan and
  storage object access policy.
- Never grant the API direct INSERT/UPDATE on `sales`, `wallet_entries`, `units`,
  `stock_movements`, settlement records or order reservation rows.

## Error codes and expected meanings

Existing errors retained include `UNKNOWN_QR`, `SALE_ID_REUSED`, `ALREADY_SOLD`,
`NOT_IN_YOUR_STOCK`, `RETAILER_NOT_APPROVED`, `EXPIRED`, `BAD_PRICE`,
`REQUEST_ID_REUSED`, `OTP_RATE_LIMIT`, `NOT_ALLOWED`, `NOT_AVAILABLE`,
`NOT_IN_TRANSIT_TO_YOU`, `UNIT_RESERVED`, `STOCK_LIMIT`, `CAPACITY_EXCEEDED`,
`RESTOCK_NOT_ALLOWED`, `DONATE_NOT_ALLOWED`, `OUT_OF_STOCK`, `ORDER_CHANGED`,
`BAD_PROOF`, `BUNDLE_MISMATCH`, `UNKNOWN_SALE`, `ALREADY_REVERSED`,
`BAD_AMOUNT`, `SETTLEMENT_OPEN`, `PAYMENT_ID_REUSED`, `UNKNOWN_SETTLEMENT`,
`AMOUNT_MISMATCH`, `DUPLICATE_PAYMENT`, `CAP_EXCEEDED`, `FEATURE_DISABLED`.

New/clarified in 011: `BAD_REQUEST` for invalid OTP/sale/order inputs;
`NOT_ALLOWED` for claim decisions by non-admin actors; `NOT_IN_YOUR_STOCK` for
claims on another retailer's unit; `WALLET_BALANCE_DRIFT` from the explicit
reconciliation assertion. `verify_otp` intentionally returns `false`, not an error,
for null/invalid hashes.

## Test status

- `tests/01_money.sql`: money split, idempotency, reversal and settlement basics.
- `tests/02_stock.sql`: dispatch, transfer, return and order invariants.
- `tests/03_security.sql`: app-role restrictions; includes PostgreSQL-version-aware
  membership grant (`WITH SET TRUE` on PostgreSQL 16+, plain GRANT before 16).
- `tests/04_concurrency.sh`: concurrent sale, retry and payment webhook behavior.
- `tests/05_settlement.sql`: expiry, late payment, duplicate payment and refund paths.
- `tests/06_hardening.sql`: null OTP, transactional balance update/reconciliation,
  restricted settings/OTP/idempotency/snapshot privileges, claim ownership/admin checks,
  bundle paise reconciliation and customer proof-upload ownership.
- `tests/07_explain.sql`: 250k-row generated keyset index-plan probe.
- None of these tests has been executed in this environment. The first run may expose
  additional PostgreSQL-version or fixture issues; report exact version and output.

## Remaining risks / decisions

1. No real PostgreSQL execution was possible here. Migration syntax, role membership,
   trigger behavior, SQL tests, concurrency outcomes and query plans remain unverified.
2. Ownership is not uniformly encoded in existing function signatures. The backend
   must enforce authenticated tenant and actor identity for stock, orders, brand
   catalog, retailer profile, returns, partner and invoice operations. Passing a UUID
   from the client is not authentication.
3. Gateway signature verification, payment-order creation, payout-provider callbacks,
   and customer order refunds are outside the database.
4. The `wallet_balance_accounts` snapshot is maintained by a trigger, but operational
   monitoring must continuously reconcile it against the ledger. Repair drift only
   through a reviewed maintenance procedure; do not manually edit snapshots.
5. The new order-proof check assumes private proof uploads are owned by the customer.
   Confirm that upload creation uses `owner_user_id = customer_user_id`.
6. The cleanup retention windows (OTP 1–7 days, sessions after expiry/revocation,
   outbox/webhook 30 days, completed idempotency 30 days) must be checked against
   compliance, provider retry and client offline-retry requirements before production.
7. `012` uses concurrent index builds; these can take time, consume I/O and leave
   invalid index remnants after cancellation. Monitor each build.
8. PITR is only real after WAL archiving is configured, monitored and restore-drilled.
   A logical dump alone is not point-in-time recovery.
9. Numeric intermediates prevent multiplication overflow, but the final stored values
   remain `bigint`; enforce product price and lifetime ledger limits at the API/product
   policy layer and alert before approaching bigint capacity.
10. Stage 3 partitioning changes uniqueness constraints and cross-tenant settlement
    design. Follow `SCALING.md`; do not partition or shard money tables without an
    accounting and idempotency redesign.


## Addendum: migration 013 (2026-12)

`013_settlement_and_scan_safety.sql` is additive; migrations 001–012 are unchanged.

- `create_settlement` now reserves the outstanding retailer debt against recent pending
  settlements, returns an exact pending retry, and rejects a different amount while
  a pending settlement exists.
- `confirm_settlement` re-checks the retailer's current outstanding debt while holding
  the retailer row lock. A late payment that would exceed the remaining debt raises
  `DUPLICATE_PAYMENT`; the verified Razorpay webhook handler records the event and
  queues a refund rather than crediting the wallet.
- `scan_attempts` and `record_scan_failure(uuid, interval)` persist failed QR scans
  in PostgreSQL. The backend fraud monitor uses this shared counter rather than a
  per-process in-memory map.

`tests/08_scan_attempts.sql` covers the durable counter. `run_all.sh` includes it.
The settlement protections still require execution under PostgreSQL 15 and 16 and
the concurrency suite. Migration 013 has not been executed in this environment.

## Backend rebuild addendum: migration 014

Migration `014_backend_workflows.sql` is additive after 013. It adds delivery/dead-letter metadata to the outbox, encrypted outbound webhook signing-secret storage, export lifecycle timestamps/error codes, webhook delivery audit, lender callback inbox retry state, partner payout requests, and KYC review audit. It adds `review_retailer_kyc(actor, record, decision, note)`, a fixed-search-path SECURITY DEFINER function that checks the actor's admin role before changing KYC status. The API app role receives only masked KYC metadata and uses this function rather than direct status updates.

The backend worker now drains refund/webhook outbox records, processes exports/lender callbacks/partner commission accrual, and invokes existing database maintenance and scoring functions. This is an in-process starter worker; use a dedicated worker service with monitoring and leases for production. Migration 014 and its SQL smoke test have not been executed here.
