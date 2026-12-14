# Demandly backend

Node.js 20+, TypeScript, Fastify and PostgreSQL (`pg`). Stock and money mutations continue to use the database functions; the API derives tenant and actor identity from authenticated claims.

**Status: rebuilt core plus partial modules (62 OpenAPI operations).** This is an engineering handoff, not a production-readiness claim. See `STATUS.md` and `HANDOFF.md` for feature coverage, known gaps and exact test results.

## Run it

The package root contains `backend/` and `database/`. From the package root:

```sh
cp backend/.env.example backend/.env
# Set independent secrets and DB passwords in backend/.env.
# WEBHOOK_ENCRYPTION_KEY: openssl rand -base64 32
docker compose -f backend/docker-compose.yml up --build
```

The API listens on `:3000`. Create an admin with `cd backend && npm run create-admin -- +919999999999 "Your Name"` and a `DATABASE_URL` pointing at the database. For local development, install backend dependencies and use the same `database/` migration scripts. The API connects as a member of `demandly_app`, never as the schema owner.

## Contract and security

- `backend/openapi.yaml` is checked against registered route declarations by `python3 backend/scripts/check_openapi.py`.
- API base path is `/api/v1`; money is integer minor units (`*_paise`).
- Brand/retailer/partner/admin identity is taken from the access token, never a body-supplied actor id.
- API keys are returned once and stored as SHA-256 hashes. Current API-key scope support is intentionally limited; see `STATUS.md`.
- Private upload files are local filesystem storage in this package. Production needs encrypted object storage and malware scanning.
- Outbound webhook secrets are AES-256-GCM encrypted using `WEBHOOK_ENCRYPTION_KEY`; set a base64-encoded 32-byte key.
- Set `LENDER_<CODE>_WEBHOOK_SECRET` per lender callback provider. Callback signatures use HMAC-SHA256 in `X-Lender-Signature`.

## Scheduled report email retries and alerting

Report email delivery uses the stable per-job key `demandly-report-<job-id>`; do not
replace it with a per-attempt or random key. Resend documents a **24-hour** retention
window for email idempotency keys: retries inside that window replay the original
successful response, while retries after expiry are no longer protected by Resend's
idempotency cache. Demandly therefore also persists each job's state and provider ID;
operators should reconcile uncertain sends older than 24 hours before manually
re-queuing them to avoid a duplicate email.

The report worker emits an `ALERT` log when it recovers stale `sending` jobs (older
than 10 minutes) or finds exhausted jobs (`failed` with 5 or more attempts). Route
these error-level log events to the production alerting system and monitor the
`agent_report_deliveries` backlog; logs alone are not an external paging integration.

## Tests

From `backend/`:

```sh
npm ci
npm run typecheck
npm run test:unit
TEST_DATABASE_URL=postgres://demandly_api:...@localhost/demandly npm run test:integration
```

From package root, `database/run_all.sh` runs migrations and SQL/concurrency tests on a disposable database. `STATUS.md` records what was and was not executable in the build environment. In this environment the full dependency install timed out and PostgreSQL tools were absent; only the explicitly listed isolated tests/static checks passed.

## Current implementation

The API retains the original 27 operations and adds module routes for uploads/documents, product editing/images, KYC review, API keys, exports, outbound webhook delivery, lender callback intake/repayments, partner commissions/payout requests, returns, capacity/score/history, settlement preferences, reports and audit reads. Workers include refund/outbox, export, lender callback, partner commission, settlement expiry, cleanup, router suggestion and trust-score jobs.

This is not a full reconstruction of the lost 107-operation backend or a complete implementation of every module 1–18. Several module workflows and live provider integrations remain partial or absent. Read `../STATUS.md` before deployment.
