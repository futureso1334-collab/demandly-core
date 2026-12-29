# Quiet Precision release checklist

Evidence is limited to work actually committed or observed. This checklist does not imply production approval.

| Area | Status | Evidence / remaining work |
|---|---|---|
| Wordmark SVG + secondary mark | DONE | `frontend/assets/logo/demandly-logo.svg`, `demandly-mark.svg`; Flutter `DemandlyLogo` and `DemandlyMark`. |
| Web favicon + manifest | DONE | `frontend/web/favicon.svg`, `manifest.json`. PNG export bundle is attached to the delivery response. |
| Old node assets in active repository tree | DONE | Superseded SVG and PNG files removed; branch tree contains no old favicon/icon file paths. |
| Canva brand collateral | DONE | [Editable final outlined-wordmark collateral kit](https://www.canva.com/d/FMxQb7PYG1p_0Uj); approved SVG assets in active folder. Old uploads moved to an archive folder because the connector has no delete operation. |
| Figma logo replacement | PENDING | Figma MCP Starter tool-call limit blocked edits; the existing Figma file has not been audited or updated. |
| Quiet Precision theme foundation | DONE | Central `AppTheme`, semantic palette, radius/motion tokens, button/input/card/dialog/table/navigation themes and page transitions. |
| All six roles use shared theme | DONE (foundation) | Admin, brand, retailer, partner, rider and customer continue to use the existing Material theme entry point. Individual visual regression is still pending. |
| Six-role before/after screenshots | PENDING | Vercel preview build was skipped by the project's ignored-build-step configuration; authenticated role screenshots cannot be honestly produced yet. |
| Customer journey functionality | PRESERVED / NOT E2E VERIFIED | Existing catalogue/cart/checkout/payment/tracking/delivery routes were not replaced. A real DB lifecycle was not run. |
| Security headers | DONE IN SOURCE | Vercel and Fastify headers include CSP, HSTS, X-Frame-Options, nosniff, Referrer-Policy and Permissions-Policy. Live response verification awaits preview/deploy. |
| Shared rate limiting | DONE IN SOURCE | Atomic Postgres-backed auth, checkout and webhook counters; migration `028_shared_api_rate_limits.sql` must be applied before backend deployment. |
| Least-privilege DB role | CODE GUARD DONE / RUNTIME PENDING | Supabase confirms `demandly_api` is LOGIN, non-superuser and NO-BYPASSRLS; current runtime is `postgres`. Render `DATABASE_URL` must be changed to the `demandly_api` login before deploying. |
| Refresh-token security | TESTS EXIST | Backend test suite includes refresh-token rotation/replay coverage; no new live auth session was exercised. |
| Razorpay webhook signature | UNIT TESTED | HMAC-SHA256 raw-body signature unit test exists and is included in backend tests. |
| Payment webhook idempotency | IMPLEMENTED / LIVE PENDING | `webhook_inbox` unique event insert and transaction guard exist; no signed live webhook was delivered in this run. |
| SEO metadata + structured data | DONE IN SOURCE | Canonical, description, OG/Twitter tags and Organization/WebSite JSON-LD in `frontend/web/index.html`. |
| Sitemap / robots / security.txt | DONE IN SOURCE | `sitemap.xml`, `robots.txt`, `.well-known/security.txt`. |
| Search Console | PENDING | Domain ownership and verification require owner-side Search Console/DNS action. |
| CI | RUNNING | Latest run is linked from the PR; Flutter tests/build, backend checks and secret scan must all finish green. |
| Real data / demo accounts | UNCHANGED | No demo profiles deleted. Current database has 0 products, 0 orders, 0 order_payments, 0 sales and 0 partner_commissions. Demo-labelled profiles remain until real replacements exist. |
| Full real transaction lifecycle | PENDING | Requires real catalogue data, real test users, Razorpay test credentials and a verified DB trace across fulfilment, delivery and settlement. |

## Environment variables / credentials to configure

Set these directly in Render/Vercel/Supabase secret settings. Do not commit values.

### Render backend
- `DATABASE_URL` — Supabase pooler URL using username `demandly_api`, not `postgres`.
- `JWT_SECRET`, `OTP_SECRET` — distinct high-entropy secrets.
- `SMS_PROVIDER=msg91`, `MSG91_AUTH_KEY`, `MSG91_OTP_TEMPLATE_ID`.
- `REPORT_EMAIL_PROVIDER=resend`, `RESEND_API_KEY`, `REPORT_FROM_EMAIL`; optional `REPORT_REPLY_TO`.
- `RAZORPAY_MODE=live`, `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET`.
- `WEBHOOK_ENCRYPTION_KEY` — base64 32-byte key.
- `OPENAI_API_KEY`.
- `PUBLIC_BASE_URL=https://demandly-core.onrender.com`.
- `CORS_ORIGINS=https://demandly-core.vercel.app`.
- `TRUST_PROXY=true`.
- `NODE_ENV=production`, `ALLOW_MOCK_PAYMENTS=false`.
- Optional operational settings: `DB_POOL_MAX`, `AUTH_RATE_LIMIT_PER_MINUTE`, `ACCESS_TTL_SECONDS`, `REFRESH_TTL_DAYS`, `SOLD_AT_MAX_FUTURE_SECONDS`, `SOLD_AT_MAX_AGE_DAYS`, `OPENAI_MODEL`, `OPENAI_TIMEOUT_MS`.

### Deployment order
1. Apply migration 028 in a non-production database and validate it using `demandly_api`.
2. Rotate/set the `demandly_api` password in Supabase and update Render `DATABASE_URL` using the Supabase pooler.
3. Configure provider secrets and test with Razorpay test mode first.
4. Wait for all CI checks and inspect a Vercel preview.
5. Run authenticated six-role tests and the full payment-to-delivery-to-settlement lifecycle.
6. Only then consider merging and production promotion.
