# Demandly backend handoff

## Package layout

- `backend/`: Fastify API, adapters, routes, OpenAPI, scripts and tests.
- `database/`: schema migrations 001–014, seed data, SQL tests, operational scripts.
- Database migration 013 is the previously packaged additive settlement/scan-safety migration. Migration 014 adds workflow support. Migrations 001–013 are retained unchanged.

## Start

1. Copy `backend/.env.example` to `backend/.env` and generate independent secrets (`JWT_SECRET`, `OTP_SECRET`, `RAZORPAY_*`, `WEBHOOK_ENCRYPTION_KEY`).
2. Set `OWNER_DB_PASSWORD` and `API_DB_PASSWORD`.
3. From the package root, run `docker compose -f backend/docker-compose.yml up --build` (or run the database migrations as the owner and start the API from `backend/`).
4. Install locked dependencies from `backend/` using `npm ci`; `backend/package-lock.json` is included. The ZIP intentionally omits generated `node_modules` and `dist` directories.

## Worker behavior

The API process starts a periodic worker loop. Set `JOBS_INTERVAL_MS` to tune the cadence. It drains refunds and outbound webhooks, processes bounded exports, lender callbacks, partner commissions/reversals, settlement expiry, database cleanup, router suggestions and trust scores. For production, deploy a dedicated worker process rather than relying on every API replica running a timer. The database claims outbox/lender work with `FOR UPDATE SKIP LOCKED`; additional lease/heartbeat controls are recommended.

## Secrets and providers

- `WEBHOOK_ENCRYPTION_KEY`: base64-encoded 32-byte AES-256-GCM key used to encrypt outbound webhook signing secrets at rest.
- `LENDER_<CODE>_WEBHOOK_SECRET`: per-lender HMAC-SHA256 callback secret; callback signature header is `X-Lender-Signature`.
- `PRIVATE_STORAGE_DIR`: private local file storage for uploads/exports. Use a private persistent volume for development only; replace with an encrypted object-storage adapter for production.
- `src/adapters/integrations.ts` documents HTTP/provider interfaces for messaging, maps, GST e-invoicing, lender APIs and object storage. Provider-specific requests are not yet wired or certified.

## Outbound webhook SSRF protection

- Outbound webhook registration and every delivery resolve DNS and reject non-public targets; delivery pins the HTTPS socket to the validated IP to mitigate DNS rebinding. Redirects are not followed. Network-level egress filtering remains recommended.

## Operational notes

- Refunds stay on the outbox and are retried; `complete_refund` records successful provider refunds and restores retailer credit if a provider refund definitively fails.
- Outbound webhooks are HMAC-SHA256 signed and retried with exponential backoff up to `max_attempts`; exhausted deliveries are dead-lettered and visible in delivery history.
- Export jobs are bounded to 10,000 rows and expire after 24 hours. Only `report` and `labels` are implemented; ERP export kinds remain provider-dependent.
- KYC routes never return the vault token. Admin review goes through `review_retailer_kyc`, which validates the admin actor in the database.
- Partner commissions accrue from sale gross value using `commission_bps`, and sale reversals create negative commission ledger entries. Validate the commission basis before enabling payouts.

## Test and deployment status

See `STATUS.md` for exact pass/blocked/not-run results. Migration 017, SQL integration tests, full TypeScript typecheck, integration suite, and live SMS provider calls were not executed in this build environment. The user confirmed the earlier tenant queue migration/update succeeded in their database. Do not deploy to production until those checks pass and the outstanding provider/security work is complete.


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
