# STATUS.md — Demandly backend rebuild

Generated 2026-12-11. This is an implementation handoff, not a production-readiness claim.

## Source baseline and database provenance

- Backend baseline: the supplied `backend.zip` (27 OpenAPI operations). The missing 107-operation archive was not available and was not reconstructed from an assumed copy.
- Database baseline: migrations 001–012 from the supplied `demandly_database_hardened.zip` were byte-compared with the previously packaged database archive. They are identical. That previous package contains additive migration `013_settlement_and_scan_safety.sql`, which is included here. The uploaded `demandly_database_hardened.zip` itself contained only migrations 001–012; migration 013 came from the prior `demandly_database_complete.zip` artifact.
- New additive migration: `014_backend_workflows.sql`. No released migrations 001–013 were edited.
- Database tree is included at `database/` next to `backend/` in the ZIP.

## Implemented in this rebuild

### Core and module API surface

- Retained the original 27-operation API and the inbound Razorpay webhook/refund-outbox code.
- Expanded the OpenAPI contract and route checker to 62 operations.
- Added private upload endpoint with 5 MB limit, PDF/JPEG/PNG signature checks, per-user ownership, and private filesystem storage (mode 0600 files).
- Added brand document submission/listing and product image attachment using owner-checked upload references.
- Added product editing, retailer capacity/score/return-history reads, settlement preferences, and return requests through the database `return_units` function with idempotency key.
- Added KYC submission and admin review queue/decisions. KYC decisions use a fixed-search-path SECURITY DEFINER function that verifies the actor is an admin; KYC vault values are not returned by the app routes.
- Added brand API-key creation/list/revocation. Keys are high entropy, displayed once, stored as SHA-256 hashes, scoped, and used by a tenant-bound API-key read endpoint.
- Added export job submission/status/download and a bounded worker for `report` and `labels` CSV exports. Files are private and expire after 24 hours.
- Added outbound webhook endpoint management, per-event delivery records, HMAC signing, retry/backoff, and dead-letter handling through the outbox worker. Sale-created events are enqueued from the sale route.
- Added signed, idempotent lender callback intake and a scheduled processor for approval/rejection/disbursement/closure and repayment events.
- Added partner commission accrual from approved partner-retailer sales, reversal entries, partner ledger reads, and payout requests with an advisory lock to prevent concurrent over-requesting.
- Added brand/retailer daily reports and admin audit-log reads.
- Added provider adapter interfaces for WhatsApp/messaging, maps/routing, GST e-invoicing, lender operations, and private object storage. These are interfaces/boundaries, not live provider integrations.

### Workers and jobs

- Kept and extended the refund outbox worker. It claims work in short transactions, performs provider I/O outside the transaction, retries with exponential backoff, dead-letters exhausted items, and calls `complete_refund` for gateway outcomes.
- Added scheduled processing for exports, outbound/refund outbox, lender callbacks, partner commission accrual/reversals, settlement expiry, database cleanup, router suggestions, and trust-score recomputation.
- Jobs run in-process at `JOBS_INTERVAL_MS` (default 30 seconds). Database locks/unique constraints provide some multi-instance coordination; production should use a dedicated worker deployment and operational leader/lease controls.

## Verification performed for this SSRF change

- Focused SSRF unit tests: 7 passed, 0 failed (TypeScript transpiled to temporary JavaScript and run with `node --test`).
- OpenAPI consistency checker: passed, 62 operations, no dangling/code-only/spec-only references.
- Full project `tsc -p tsconfig.json --noEmit`: not cleanly executable in this environment because project dependencies and `@types/node` were unavailable; diagnostics were dominated by missing `fastify`, `pg`, and Node type declarations.
- `npm install --ignore-scripts --no-audit --no-fund`: timed out; the full backend test suite was therefore not run.
- No live external HTTPS delivery, DNS provider, database, or integration test was run.

## Important limitations — do not treat as production complete

- The backend is rebuilt from the 27-operation source, not the lost 107-operation version. The additional modules are an implementation based on the available schema/handoff, not a reconstruction of unavailable 107-operation behavior.
- Several module surfaces remain partial. Full customer order lifecycle, hub/rider routing APIs, claims/risk-pool review, discovery/promotions/bundles, map route optimization, complete tax/invoice lifecycle, and some admin controls are not exposed as full API workflows.
- Export worker currently generates `report` and `labels` CSVs. `tally`, `zoho`, and `erp` jobs fail with `EXPORT_FAILED` until their provider mappings/adapters are wired. No unbounded export is permitted.
- Webhook delivery is implemented for sale-created events. Other domain event publishers and replay tooling are not complete. URL destinations are HTTPS-only but still require an outbound egress allowlist/private-address defense before production.
- API-key auth currently supports a single read scope and a limited product read endpoint. Fine-grained scope middleware, per-key rate limits, rotation workflow UX and broader API-key route coverage remain.
- KYC workflow uses metadata and masked identifiers. Actual document verification, external KYC vendor calls, malware scanning, reviewer access to vault documents, and compliance retention are not implemented.
- Lender callback processing assumes callback fields `event_id`, `application_id`, `event_type`, optional `lender_ref`, and `amount_paise`; lender name/code matching must be configured and validated against each real provider. No live lender API adapter is wired.
- Partner payout requests are recorded and balance-checked; no payout provider disbursement/reconciliation is implemented. Commission basis is configured partner BPS multiplied by gross sale price; confirm this commercial rule with the business owner.
- Local private filesystem storage is implemented as a development adapter. Production requires durable encrypted object storage, malware scanning, backups, retention enforcement and preferably short-lived signed downloads.
- WhatsApp, maps, GST e-invoice, lender API and object-storage adapters are interfaces only. Live credentials/provider certification are not available in this environment.
- Scheduled jobs are in-process and not a substitute for a managed queue/worker fleet. Weekly reports, alerts, ageing notifications, settlement payout orchestration, and operational monitoring alerts are still outstanding.
- `WEBHOOK_ENCRYPTION_KEY` must be base64-encoded 32 bytes. `LENDER_<CODE>_WEBHOOK_SECRET` must be set per lender. Secrets must be supplied through a secret manager in production.

## Verification performed here

- `python3 scripts/check_openapi.py`: PASS — 62 operations, no route/spec drift or dangling references.
- OpenAPI YAML parse: PASS — 54 paths.
- TypeScript syntax transpilation: PASS — 38 TypeScript files, no syntax diagnostics. Temporary-stub typecheck: PASS with minimal hand-written Fastify/pg declarations (not a substitute for checking against the actual package typings).
- Isolated unit tests for API-key hashing, upload signature validation, path traversal protection, and authenticated webhook-secret encryption: PASS — 4/4. Compiled with the globally available TypeScript compiler and Node 22 type declarations, then run with `node --test`.
- `npm run typecheck`: NOT PASSED / BLOCKED — project dependencies and Node typings are not installed; compiler output is dominated by missing `fastify`, `pg`, `@types/node` and resulting type cascades. No claim of a clean project typecheck.
- `npm install --ignore-scripts --no-audit --no-fund`: timed out; dependencies were not installed and no lockfile was produced.
- `npm run test:unit`: NOT RUN — `tsx` is unavailable (`tsx: not found`).
- Integration tests: NOT RUN — `tsx`, Fastify/pg dependencies, and a migrated PostgreSQL test database are unavailable.
- Database migrations/tests: NOT RUN — `psql`, `createdb`, Docker and a PostgreSQL server are unavailable. This includes migrations 013/014, SQL suite 01–09 and concurrency suite 04.
- Live Razorpay, SMS, webhook, lender, WhatsApp, maps, GST e-invoice and payout provider calls: NOT RUN.

## Required before staging/production

1. Run `npm ci`, `npm run typecheck`, unit and integration suites on Node 20/22 with real dependencies.
2. Run `database/run_all.sh` on disposable PostgreSQL 15 and 16. Review and execute migration 014, including KYC role/enum permissions and the 014 SQL test.
3. Add route-level integration tests for exports, KYC review authorization, API-key scope/revocation, outbound webhook retry/dead-letter, lender callback replay, partner commission reversal/payout concurrency, and return idempotency.
4. Wire provider adapters and test sandbox/live credentials. Confirm lender event schemas and partner commission contract.
5. Replace local storage with private encrypted object storage; add malware scanning, URL egress policy, webhook endpoint SSRF defenses, rate limits and key-scope enforcement.
6. Move scheduled jobs to a dedicated worker/queue with leases, metrics, alerts, and operational runbooks. Run backup/PITR restore drills and wallet reconciliation.
7. Review all new SQL, API scopes, PII handling, retention, and commercial calculations with the database/security/compliance owners.

## Security fix — outbound webhook SSRF (2026-12-11)

- Registration validates the HTTPS URL and resolves all DNS A/AAAA answers before saving. It rejects the hostname if resolution fails, returns no answers, or any answer is not globally routable.
- Delivery repeats DNS resolution immediately before every outbound attempt, so stored endpoints are rechecked and DNS changes are not trusted.
- The HTTPS connection is pinned to one of the exact validated IP addresses through a custom lookup callback, preventing a DNS-rebinding gap between validation and socket connection. TLS certificate verification remains enabled and uses the URL hostname. Redirects are not followed.
- IPv4 private, loopback, link-local, shared-address, documentation, benchmarking, multicast, reserved, and Azure platform metadata address ranges are blocked. IPv6 is allow-listed to global-unicast space with ULA, link-local, loopback, multicast, mapped-private, documentation, transition and other special-purpose ranges rejected. Mixed public/private DNS answers fail closed.
- Added `test/unit/webhook-ssrf.test.ts` covering address classes, metadata targets, URL policy, mixed DNS responses, DNS errors, literals, and delivery-time re-resolution. The 7 focused tests were transpiled and executed with Node's test runner: 7/7 passed.
- Limitation: DNS policy uses a conservative special-use range deny/allow policy and does not guarantee reachability of every globally routed address. Network egress controls should additionally deny internal/metadata destinations at infrastructure level.


## AI Agents integration status

- Backend OpenAI analysis is wired through `OPENAI_API_KEY` and the configured `OPENAI_MODEL` (default `gpt-4o-mini`).
- Four authenticated agent endpoints query PostgreSQL before AI analysis; no synthetic business records or fake AI fallback are used by these endpoints.
- Flutter Agent Center is connected for admin, brand, and retailer roles through the shared authenticated API client.
- Stock Advisor now rejects brand/retailer principals without a linked tenant ID before running SQL.
- Not yet live-verified against the user's Supabase records or OpenAI account. Flutter analyzer/build was unavailable in the build environment; do not treat source integration as an end-to-end pass.


## Release audit update — 2026-12-13

- Compared this release archive against the supplied `Demandly-Full-Project.zip`; the release preserves the full project tree and adds the AI-agent source changes and Flutter Agent Center. The current SMS-updated ZIP intentionally excludes generated `node_modules` and `dist`; the launcher installs locked dependencies and builds from source. The archive integrity check passed.
- Restored `backend/.env.example` and documented OpenAI plus optional tenant report SMS provider environment variables. No real credentials are included.
- Fixed the existing production-config unit-test fixture to provide the valid `WEBHOOK_ENCRYPTION_KEY` that production configuration requires.
- Previous archive verification: backend bundled unit tests passed 31/31 after the fixture correction. The current SMS update has separate focused test results listed below.
- `npm ci` timed out in this environment, so dependency-backed `npm run typecheck` and `npm test` were not run. Flutter SDK was unavailable, so Flutter analyze/build/tests were not run. Live Supabase queries, OpenAI calls, SMS delivery, and database migrations were not run.
- The user confirmed the tenant-aware `agent_report_deliveries` queue update (migration 016 plus tenant columns/indexes) ran successfully in their database. New migration 017 has not been applied; review and back up before applying.


## Tenant report SMS update (2026-12-14)

- Replaced the former Resend/email recipient flow with scheduled SMS-only delivery.
- Added MSG91 Flow and Twilio provider adapters behind `ReportSmsProvider`; credentials are environment-only. WhatsApp is not implemented.
- Scheduled jobs enumerate brands, retailers, and admins separately. Brand/retailer reports receive tenant-specific principals; admin reports use an admin principal for the individual verified admin recipient.
- Recipient functions resolve `public.users.phone`, require a matching `auth.users.phone`, `phone_confirmed_at IS NOT NULL`, and `deleted_at IS NULL`. Phone is checked again immediately before send. The inspected public schema has no `retailers.phone` column; retailer lookup uses `retailers.user_id` -> `public.users.phone`.
- Queue statuses now include `not_configured` and `skipped`; provider requests have a 10-second timeout and failed jobs retry up to five attempts. Missing credentials do not send and are reported as `NOT_CONFIGURED`.
- Added `database/migrations/017_tenant_report_sms.sql`. It reuses the existing tenant queue, adds restricted phone functions, and makes admin idempotency per admin `tenant_id` (the previous admin period-only unique index could suppress delivery to all but one admin).
- Added unit test source for phone normalization/provider configuration and a Brand A vs Brand B SQL-scope isolation test.
- `npm run build`: NOT PASSED / BLOCKED — the supplied `node_modules/@types/node` and `node_modules/@types/pg` directories were empty; TypeScript reports TS2688.
- Focused report SMS and Brand A/Brand B SQL-scope tests: 4/4 PASS when the affected TypeScript modules were transpiled to a temporary directory and executed with Node's test runner. Full `npm test` remains NOT RUN because `tsx` is absent.
- Live migration 017 execution, DB isolation with seeded Brand A/Brand B records, MSG91/Twilio credentials, and actual SMS delivery: NOT TESTED. Current DB has no brand/retailer/auth users, so end-to-end recipient delivery cannot be proven yet.
