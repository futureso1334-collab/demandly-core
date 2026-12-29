# Demandly security and release runbook

This feature branch does not change production secrets or deploy production services.

## Required runtime environment

- `DATABASE_URL`: Supabase Postgres connection string using the `demandly_api` login role, not `postgres` or `service_role`. The inspected role is non-superuser and does not have BYPASSRLS. Rotate/set its password in Supabase and update Render directly; never commit it.
- `DB_POOL_MAX`: connection pool size (default 10).
- `JWT_SECRET`, `OTP_SECRET`: distinct random values, at least 32 characters each.
- `SMS_PROVIDER=msg91`, `MSG91_AUTH_KEY`, `MSG91_OTP_TEMPLATE_ID`: production OTP delivery. SMS remains separate from report email.
- `REPORT_EMAIL_PROVIDER=resend`, `RESEND_API_KEY`, `REPORT_FROM_EMAIL`; optional `REPORT_REPLY_TO`.
- `RAZORPAY_MODE=live`, `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET`.
- `WEBHOOK_ENCRYPTION_KEY`: base64-encoded 32-byte key.
- `OPENAI_API_KEY`: required by the current backend config for AI agents.
- `PUBLIC_BASE_URL`: public backend URL used for payment links.
- `CORS_ORIGINS`: exact comma-separated allowed frontend origins.
- `TRUST_PROXY=true`: only when running behind the trusted Render proxy.
- Runtime mode: `NODE_ENV=production`, `ALLOW_MOCK_PAYMENTS=false`.
- Optional operational values: `DB_POOL_MAX`, `ACCESS_TTL_SECONDS`, `REFRESH_TTL_DAYS`, `AUTH_RATE_LIMIT_PER_MINUTE`, `SOLD_AT_MAX_FUTURE_SECONDS`, `SOLD_AT_MAX_AGE_DAYS`, `OPENAI_MODEL`, `OPENAI_TIMEOUT_MS`.

## Security changes in this branch

- Frontend Vercel response headers include CSP, HSTS, X-Frame-Options, X-Content-Type-Options, Referrer-Policy and Permissions-Policy.
- Fastify API responses include corresponding transport, framing, content-type, referrer and permissions headers; its CSP disallows browser execution for API responses.
- Auth, checkout and Razorpay webhook rate limits use a shared Postgres counter in `api_rate_limits`, rather than a process-local map. Migration `028_shared_api_rate_limits.sql` must be applied before deploying this backend branch.
- Production startup fails closed if the database connection authenticates as `postgres`. Change Render's `DATABASE_URL` to the `demandly_api` login role before deploying this branch.
- Refresh-token rotation/replay protection is already covered by integration tests in `backend/test/integration/auth.test.ts`.
- Razorpay webhook signature validation and event de-duplication are implemented in `backend/src/routes/webhooks.ts`; live-provider end-to-end verification still requires configured Razorpay test/live credentials and a real signed webhook delivery.

## Release sequence

1. Apply migration 028 to a non-production database first and validate the rate-limit policy under the `demandly_api` role.
2. Set Render `DATABASE_URL` to the least-privilege `demandly_api` role and configure required provider variables.
3. Run backend unit/integration tests, Flutter analyze/build and secret scanning in CI.
4. Validate each role's live data flows and customer checkout against a test payment environment.
5. Review the PR. Do not merge or promote to production until these checks pass.

## Known limitations

- Figma MCP currently reports a Starter-plan call limit; its old canvas assets have not yet been audited or replaced.
- The Flutter app's six role workspaces share the updated central theme, but every screen still needs visual regression review; a passing Flutter build is not proof of pixel-level consistency.
- No real product/order/payment lifecycle was created as part of this design branch. Existing production rows and demo-labelled profiles were not deleted or altered.
- Before/after role screenshots require an authenticated preview and valid test accounts. Do not use fabricated records as evidence.
