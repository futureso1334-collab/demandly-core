# Demandly

Demandly is a Flutter web/mobile client backed by a TypeScript/Fastify API and Supabase PostgreSQL.

## Live deployment

- Web client: https://demandly-core.vercel.app
- API: https://demandly-core.onrender.com
- Health checks: `/health` and `/api/v1/health` (both query PostgreSQL)

The Flutter web production build must use `API_MODE=real` and
`API_BASE_URL=https://demandly-core.onrender.com/api/v1`. Keep real-mode builds
separate from local mock/test builds.

## Backend environment

Required runtime settings include `DATABASE_URL` (use the Supabase IPv4 pooler
host for Render), `JWT_SECRET`, `OTP_SECRET`, `OPENAI_API_KEY`,
`SMS_PROVIDER`, `SMS_HTTP_URL`, `SMS_HTTP_TOKEN`, and
`WEBHOOK_ENCRYPTION_KEY`. Keep credentials in Render's environment settings,
never in Git.

### Razorpay

The backend accepts `RAZORPAY_MODE=mock` or `RAZORPAY_MODE=live`.
Mock mode is a controlled simulation, not a real payment processor. For an
intentional mock-testing deployment, set `RAZORPAY_MODE=mock` and
`ALLOW_MOCK_PAYMENTS=true`, plus a private `RAZORPAY_WEBHOOK_SECRET` used to
sign simulated webhook events. Keep this opt-in enabled only during testing.
The `backend/scripts/mock-pay.ts` helper supports both `payment.captured` and
`payment.failed`. To enable live Razorpay later, set:

- `RAZORPAY_MODE=live`
- `ALLOW_MOCK_PAYMENTS=false`
- `RAZORPAY_KEY_ID`
- `RAZORPAY_KEY_SECRET`
- `RAZORPAY_WEBHOOK_SECRET`

Use Razorpay test credentials before enabling live transactions. No source-code
change is intended when switching from test credentials to live credentials.

### OTP / SMS

The backend now includes a native MSG91 OTP adapter. Configure
`SMS_PROVIDER=msg91`, `MSG91_AUTH_KEY`, and `MSG91_OTP_TEMPLATE_ID`.
The adapter calls MSG91 SendOTP and Verify OTP endpoints; the application
continues to enforce its database-backed per-phone attempt limits and single-use
OTP state as an additional check. The MSG91 OTP template must be approved and
mapped to the correct Indian DLT template and sender ID in the MSG91 console;
the sender/DLT mapping is attached to the MSG91 template, not passed as an
arbitrary request field. Do not switch production until the configured template
has been tested against a real handset. The old generic HTTP adapter remains
only as a migration fallback; it does not provide provider-side OTP verification.

### Scheduled report email

Scheduled tenant reports use Resend. Set `REPORT_EMAIL_PROVIDER=resend`,
`RESEND_API_KEY`, and `REPORT_FROM_EMAIL`; optionally set
`REPORT_REPLY_TO`. If these are absent, the worker records
`NOT_CONFIGURED` and does not claim that an email was sent. A successful
provider test send is still required after configuration.

## AI agents

The backend provides authenticated endpoints under `/api/v1`:

- `POST /agents/sales-insights`
- `POST /agents/stock-advisor`
- `POST /agents/retailer-support`
- `POST /agents/report`

Agent responses are grounded in database records and OpenAI analysis. An empty
dataset is reported as empty rather than replaced with fabricated business
metrics.

## Database migrations

Migrations are manual and must be applied to the existing Supabase database
only after reviewing the migration history and taking a backup. Do not run
`load_database.sh`, `database/run_all.sh`, or the initial schema against an
already-populated production database without a reviewed migration plan.

Migration 020 is present and the connected `demandly-api.` Supabase project
contains `retailer_support_tickets` with RLS enabled. A live insert/select
verification was performed and the temporary verification row was removed.
The applied schema uses `description` and `priority`; backend support routes
map `description AS message` to the API contract. The migration file must remain
in sync with that schema for new environments.

## Current release verification boundary

The latest GitHub `main` commit has a successful Vercel production build and
the Render service is live. This is deployment/health evidence, not a complete
business acceptance test. The six-role workflows, real MSG91 OTP delivery,
Resend report delivery, production Razorpay payments/refunds, full settlement
and rider lifecycle, and all database migrations still require live integration
verification. Do not describe the marketplace as fully production-ready until
those tests pass.
