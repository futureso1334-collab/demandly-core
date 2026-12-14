# Demandly

Demandly contains a Flutter frontend, a TypeScript/Fastify API, and PostgreSQL migrations.

## Start the backend (existing configured environment)

The launcher uses `./backend.env` when present, otherwise it uses the existing private `~/demandly/backend.env` file. It loads secrets without printing them, installs locked dependencies if needed, builds the backend, and starts the API after the database health check succeeds.

From the project directory run:

```bash
./run_backend.sh
```

`OPENAI_API_KEY` is required for the four real AI agents. Set it in the private backend environment file; do not put it in source control or a release ZIP. The configured default model is `gpt-4o-mini`; override with `OPENAI_MODEL` if desired.

## AI agents

The Flutter UI exposes the Agent Center from the admin and brand workspaces and from the retailer More tools. It first loads the role-authorized agent list from `GET /api/v1/agents`, then invokes the matching authenticated POST endpoint. It displays the returned analysis and database evidence; it does not substitute local demo responses.

Authenticated API endpoints (under `/api/v1`):

- `POST /agents/sales-insights` — reads sales, product, retailer, and reversal records for the caller's authorized scope.
- `POST /agents/stock-advisor` — reads active products, batches, units, sales velocity, and expiry data; calculates stock cover and reorder quantities.
- `POST /agents/retailer-support` — reads only the authenticated retailer's orders and settlement records.
- `POST /agents/report` — combines sales and stock evidence into a report.

The backend queries PostgreSQL first, then sends the resulting evidence to OpenAI for analysis. There is no mock AI response or synthetic business data fallback. If there are no records, the endpoint explicitly reports no data; if OpenAI is unavailable, it returns an upstream error instead of fabricated analysis.

## Scheduled tenant report SMS

V1 delivery is SMS-only. Configure `REPORT_SMS_PROVIDER=msg91` plus `MSG91_AUTH_KEY`, `MSG91_TEMPLATE_ID`, and `MSG91_SENDER_ID`, or use Twilio with `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN`, and `TWILIO_FROM`. Missing credentials produce `NOT_CONFIGURED`; the report worker never pretends a message was sent. MSG91 requires an approved DLT Flow template with a `VAR1` variable. Delivery provider requests have a 10-second timeout and retry at most five times. WhatsApp is not enabled in v1.

Recipient phones come from `public.users.phone` and are sent only when they match a confirmed, non-deleted `auth.users` phone. The inspected schema has no `retailers.phone` column; retailer recipients use `retailers.user_id` to reach `public.users.phone`.

## Database safety

Do not run `load_database.sh` or `database/migrate.sh` against an existing database without a verified backup and a migration-history/schema review. The initial schema file creates core types and tables and is not a safe rerun against an already-populated database. Migration `016_agent_report_deliveries.sql` creates the durable report queue. Migration `017_tenant_report_sms.sql` adds tenant-scoped SMS recipients and restricted verified-phone lookup functions; review and apply it separately after a backup. Neither migration is auto-applied by the launcher.

## Release validation status

The source archive is structurally valid. The AI integration is source-integrated, but this release has not been validated against the user's live Supabase database or OpenAI account. Do not interpret a successful API process health check as proof that all business queries, SMS delivery, or Flutter workflows have passed end-to-end testing.
