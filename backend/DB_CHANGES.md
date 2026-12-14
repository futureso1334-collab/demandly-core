# DB_CHANGES.md

Findings from running `database/run_all.sh` for the first time. `/database` was not edited; the patches below are for the database engineer to apply.

## What was run
PostgreSQL **16.15** (15 was not available here, so 15 is untested). `run_all.sh` ran as a superuser and again as a plain role with only `CREATEDB` and `CREATEROLE` (the role its header asks for), on a clean cluster each time.

| Run | Result |
| --- | --- |
| Superuser | Migrations 001-008, seed, tests 01-03 and the concurrency test all pass. No SQL errors. |
| Plain owner role (`CREATEDB CREATEROLE`) | `tests/03_security.sql` **errors**, and `run_all.sh` still prints `ALL PASSED` (defects 1 and 2). |

## Defects

### 1. `run_all.sh` reports success when a test fails
`psql ... && echo "PASS"` inside a `for` loop does not stop `set -e`, so a failing test is ignored. Observed: `ERROR: permission denied to set role "demandly_app"`, then `ALL PASSED`, exit code 0.

```diff
--- run_all.sh
+++ run_all.sh
-for t in tests/0[123]_*.sql; do psql -X -q -v ON_ERROR_STOP=1 -f "$t" >/dev/null && echo "PASS $t"; done
+for t in tests/0[123]_*.sql; do
+  psql -X -q -v ON_ERROR_STOP=1 -f "$t" >/dev/null || { echo "FAIL $t"; exit 1; }
+  echo "PASS $t"
+done
```

### 2. `tests/03_security.sql` cannot `SET ROLE demandly_app` for a non-superuser owner
On PostgreSQL 16 a `CREATEROLE` user that creates a role gets `ADMIN` on it but not `SET`, so `SET ROLE demandly_app` fails. (The first run, as superuser, hid this.) Patch: grant `SET` to the current user first.

```diff
--- tests/03_security.sql
+++ tests/03_security.sql
 BEGIN;
+DO $$ BEGIN
+  IF current_setting('server_version_num')::int >= 160000 THEN
+    EXECUTE 'GRANT demandly_app TO CURRENT_USER WITH SET TRUE';
+  ELSE
+    EXECUTE 'GRANT demandly_app TO CURRENT_USER';
+  END IF;
+END $$;
 SET ROLE demandly_app;
```
Verified: with both patches, all four suites pass as the plain owner role.

### 3. Gap: a shop can pay the same debt twice (money)
`create_settlement` limits the amount to what is owed now, but pending settlements do not reduce that limit, and `confirm_settlement` does not re-check. Reproduced as `demandly_app`: a shop owing 19440 opened two settlements of 19440; both were confirmed; the balance ended at **+19440** (the platform now "owes" the shop what it just paid).

Recommended fix (not applied, needs a design call on abandoned payments): in `create_settlement`, subtract open pending settlements created in the last N minutes from `v_max`, and in `confirm_settlement` raise `DUPLICATE_PAYMENT` (so the backend refunds) when a retailer payment exceeds what is still owed. **Backend mitigation in place:** `POST /settlements` takes a per-shop advisory lock and refuses amounts that, with the shop's pending settlements from the last hour, exceed the debt. This does not cover a payment completed after its settlement is an hour old.

## Smaller notes
- `fraud_flags` only holds what the database writes (`suspicious_sale_time`). The backend adds `repeated_invalid_scans`, `price_far_below_mrp` and `sale_velocity`. Failed-scan counting is in memory per API instance; a `scan_attempts` table would make it durable and shared.
- `settlements` has no expiry for pending rows, which is why the backend uses a one-hour window.
- `create_batch` accepts an expiry date in the past; `dispatch_units` then refuses the units with `EXPIRED`. Harmless, but the batch is created.
- `begin_op` compares arguments exactly, including array order. The backend sorts and de-duplicates `qr_codes` before calling so retries are stable.

## Rebuild addendum (migrations 013–014)

The backend package uses the previously delivered additive migration `013_settlement_and_scan_safety.sql` (durable scan attempts and retailer settlement overpayment protection) and adds `database/migrations/014_backend_workflows.sql` for export lifecycle columns, webhook signing/delivery logs, lender callback inbox/retries, partner payout records, KYC review events and the admin-validated KYC review function. Migrations 001–013 remain unchanged. Migration 014 has not been executed against PostgreSQL in this environment; see `STATUS.md`.


## Migration 017 — tenant-scoped report SMS

`017_tenant_report_sms.sql` is additive to the existing report queue. It creates restricted verified-phone lookup functions, grants only the intended public wrappers to `demandly_api`, adds `not_configured`/`skipped` queue states, and uses a per-admin tenant key for idempotency. Review against the live Supabase schema and backup before applying. Do not run it from the application launcher.
