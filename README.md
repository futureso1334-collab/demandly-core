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
Mock mode is for non-production testing only; production config deliberately
rejects mock payments. To enable live Razorpay later, set:

- `RAZORPAY_MODE=live`
- `RAZORPAY_KEY_ID`
- `RAZORPAY_KEY_SECRET`
- `RAZORPAY_WEBHOOK_SECRET`

Use Razorpay test credentials before enabling live transactions. No source-code
change is intended when switching from test credentials to live credentials.

### OTP / SMS

The current `SMS_PROVIDER=http` adapter sends a generic JSON request
`{ "to": phone, "message": text }` with a bearer token to `SMS_HTTP_URL`.
This is not a native MSG91 adapter or proof that an MSG91 DLT template is
configured. Verify the gateway's expected payload, authorization format,
approved template, sender ID, and delivery callback before treating OTP as
production-verified.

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

Migration `020_retailer_support_tickets.sql` creates
`retailer_support_tickets`. Confirm it is applied and test it with the
application database role before enabling the support ticket UI. The repository
contains migrations through 020, but repository presence alone does not prove
that Supabase has applied them.

## Current release verification boundary

The latest GitHub `main` commit has a successful Vercel production build and
the Render service is live. This is deployment/health evidence, not a complete
business acceptance test. The six-role workflows, real MSG91 OTP delivery,
Resend report delivery, production Razorpay payments/refunds, full settlement
and rider lifecycle, and all database migrations still require live integration
verification. Do not describe the marketplace as fully production-ready until
those tests pass.
