# Demandly AI Agents — implementation and API guide

Demandly has four authenticated, database-grounded AI agents. Each agent reads records from PostgreSQL within the authenticated user's permitted tenant scope, then sends only the selected evidence to OpenAI for analysis. The agents are read-only: they do not create orders, change stock, issue refunds, or mutate settlements.

## Agents

1. **Sales Insights** — reads non-reversed sales, product details, period totals and daily sales series; brand and retailer access is tenant-scoped.
2. **Stock Advisor** — reads active products, retailer-held units, 30-day non-reversed sales velocity and expiry dates; backend calculates stock cover and MOQ-rounded reorder suggestions before AI analysis. Retailer/brand identities must be linked; missing tenant identity is rejected rather than querying unscoped data.
3. **Retailer Support** — reads only the authenticated retailer's own orders and retailer settlement records. It cannot cancel orders, issue refunds, or change payment status.
4. **Report Agent** — combines Sales Insights and Stock Advisor evidence into daily/weekly tenant-scoped reports. Scheduled delivery is SMS-only in v1; WhatsApp can be added behind the provider interface later.

There is no synthetic business data or mock AI response in these agent endpoints. If the database returns no relevant rows, the endpoint reports no data and does not call OpenAI. If OpenAI is unavailable or returns an invalid response, the request fails with an upstream error instead of substituting a fabricated answer.

## API

Base URL: `http://YOUR_SERVER:3000/api/v1`

All agent endpoints require `Authorization: Bearer <access_token>`.

```http
GET  /agents
POST /agents/sales-insights
POST /agents/stock-advisor
POST /agents/retailer-support
POST /agents/report
```

The Flutter app includes an AI Agents screen for admin and brand workspaces and in the retailer More tools. It calls these same authenticated endpoints through the shared API client. No OpenAI key is sent to the Flutter client.

## OpenAI configuration

Set `OPENAI_API_KEY` in the private backend environment file (`~/demandly/backend.env` or the release's private `backend.env`). The default model is `gpt-4o-mini`; `OPENAI_MODEL` and `OPENAI_TIMEOUT_MS` may override the model and request timeout. Never place the key in Flutter build arguments, source code, or a release ZIP.

## Scheduled report SMS (v1)

Scheduled reports are generated independently for each brand, retailer, and admin recipient. Brand reports are scoped by `brands.id`; retailer reports by `retailers.id`; admin reports use the global admin scope. The queue is idempotent per tenant and report period. The recipient is resolved from `public.users.phone` and must match `auth.users.phone`, with `phone_confirmed_at IS NOT NULL` and `deleted_at IS NULL`. The current schema has no `retailers.phone` column, so retailer phone lookup also uses the linked `public.users.phone`. The recipient is revalidated immediately before sending.

Apply `database/migrations/017_tenant_report_sms.sql` only after reviewing it against the live schema and taking a verified backup. It creates restricted SECURITY DEFINER phone lookup functions and grants execution to `demandly_api`. It also updates the admin uniqueness index to include `tenant_id`, so each verified admin can receive one copy without suppressing other admins.

Configure `REPORT_SMS_PROVIDER=msg91` with `MSG91_AUTH_KEY`, `MSG91_TEMPLATE_ID`, and `MSG91_SENDER_ID`, or `REPORT_SMS_PROVIDER=twilio` with `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN`, and `TWILIO_FROM`. MSG91 requires an approved DLT Flow template with a `VAR1` placeholder. Missing credentials produce `NOT_CONFIGURED`; no mock delivery is used. SMS provider requests time out after 10 seconds and queue retries are limited to five attempts.

`POST /agents/report` generates a report only; delivery is performed by the scheduled worker. There is no public endpoint accepting a caller-supplied recipient.

## Validation boundaries

A successful backend startup/health check confirms that the process can start and reach the database with `SELECT 1`; it does not prove that each business query has compatible live schema/data or that the OpenAI account accepts a request. This release has not been validated against the user's live Supabase records or OpenAI account from the build environment. The Flutter agent screen has been source-integrated but Flutter analyzer/build could not be run in this environment. Do not describe those end-to-end checks as passed until they are actually run.
