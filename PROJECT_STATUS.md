# Project status


## Source hardening pass — 2026-12-14

### Completed in this pass

- **Production safety:** `load_database.sh` no longer writes `DEV_FIXED_OTP=123456` or forces `NODE_ENV=development`. Production config now requires explicit `SMS_PROVIDER=http` and `RAZORPAY_MODE=live`; the existing config checks require the real SMS URL/token and Razorpay key/secret/webhook secret. Mock providers remain rejected in production. `backend/src/adapters/sms.ts` was not modified.
- **Migration numbering:** documented migration `015` as an intentional gap in `database/README.md`. Migration `016` and migrations `018`/`019` were retained unchanged.
- **Role menus:** added `FEATURE_ROLE_SPECIFIC_PORTALS` (default `false`), a demo-only gate, and an empty `backendVerifiedRoleModuleIds` allowlist. Only common `/me` remains visible in the generic role portal; unverified role-specific items remain hidden.
- **Retailer tools:** kept `GET /retailer/capacity` read-only and removed the frontend capacity write control and POST call. The retailer More menu now exposes only supported disputes, capacity, trust score and profile entries.
- **Brand screens:** dedicated brand workspace is unreachable in real mode and gated by the same default-OFF demo flag. The registered workspace list excludes unsupported documents, exports, stock map, insight, promotions, price rules, returns-listing and invoice screens. Registered screens are checked against OpenAPI by CI.
- **OpenAPI:** corrected emitted statuses and response schemas for API-key creation (201), export job creation (202), upload creation (201), webhook endpoint creation (201), and partner payout requests (202). `python3 scripts/check_openapi.py` passes (67 operations).
- **Resend:** retained stable per-job idempotency key `demandly-report-<job-id>`. Documented Resend's 24-hour key retention and added error-level alert logs for stale sending recovery and exhausted report jobs.
- **CI:** added `backend/scripts/check_frontend_routes.py` to verify visible common role menu paths and the registered brand screen API targets against OpenAPI; CI runs it.

### Validation results

- PASS — `bash -n load_database.sh`.
- PASS — `python3 backend/scripts/check_openapi.py` (67 operations; no dangling refs or route drift).
- PASS — `python3 backend/scripts/check_frontend_routes.py`.
- BLOCKED — `cd backend && npm install`: dependency installation timed out in this environment; the globally available `tsc` could not resolve missing `@types/node` and `@types/pg`, and `tsx` was unavailable, so build and test execution are blocked by incomplete dependencies.
- BLOCKED — `cd frontend && flutter analyze && flutter test`: Flutter SDK is not installed in this environment.
- BLOCKED — database migration execution: PostgreSQL client/server and Docker are unavailable; no migrations or SQL tests were executed.

### Remaining limitations / follow-up

- Role-specific portal modules remain intentionally hidden until each is verified and added to `backendVerifiedRoleModuleIds` with a passing route-contract check.
- Dedicated brand screens remain demo-only. Their feature flag must not be enabled in real/prod builds; backend work is still required for the excluded brand modules.
- Runtime/type/test validation and PostgreSQL migration tests must be completed on a full-dependencies machine before release.
- The CI route checker validates registered navigation targets and OpenAPI operations; it does not replace runtime authorization, payload-validation, or end-to-end tests.
