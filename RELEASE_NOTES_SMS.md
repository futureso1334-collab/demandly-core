# Demandly — tenant report SMS release update

## Implemented

- Scheduled Report Agent delivery is SMS-only in v1; WhatsApp remains a future adapter implementation.
- MSG91 Flow and Twilio providers are implemented behind `ReportSmsProvider`.
- Provider credentials are read only from backend environment variables. No credentials are included in this archive.
- Missing or incomplete provider configuration returns `NOT_CONFIGURED`; no mock report SMS is sent.
- Brands, retailers, and admins are enumerated independently. Reports are built with the matching tenant principal; admin reports use global admin scope and are delivered separately to each verified admin.
- Recipient resolution uses `public.users.phone`, matched against `auth.users.phone`, and requires `phone_confirmed_at IS NOT NULL` and `deleted_at IS NULL`.
- The phone is re-resolved immediately before delivery. Missing/invalid verified numbers are skipped and logged.
- Indian 10-digit mobile numbers are normalized to `+91`; E.164 numbers are retained.
- Queue uses tenant type/id and report period for idempotency. Admin uniqueness includes `tenant_id` so multiple admins do not suppress each other's report.
- SMS provider HTTP requests time out after 10 seconds. Queue attempts are capped at five with exponential retry delay.
- Removed the old email report endpoint and Resend/global email recipient configuration.

## Important schema observation

The inspected `public.retailers` table has `id` and `user_id`, but no `phone` column. Therefore retailer phone is resolved through `retailers.user_id -> public.users.id -> public.users.phone`, and then checked against `auth.users` verification. Brand uses the equivalent `brands.user_id` mapping.

## Database action required

The user has already confirmed that the tenant-aware queue update ran in the live database. This archive adds `database/migrations/017_tenant_report_sms.sql` for verified-phone functions, queue status values, grants to `demandly_api`, and per-admin idempotency. It has NOT been run here. Review it against the live schema and take a verified backup before applying it as the privileged database owner.

## Provider configuration

For MSG91 set `REPORT_SMS_PROVIDER=msg91`, `MSG91_AUTH_KEY`, `MSG91_TEMPLATE_ID`, and `MSG91_SENDER_ID`. The MSG91 Flow template must be approved for the relevant Indian DLT requirements and include the `VAR1` variable.

For Twilio set `REPORT_SMS_PROVIDER=twilio`, `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN`, and `TWILIO_FROM`.

Do not place credentials in source code, Flutter build arguments, or this ZIP.

## Validation

- Focused report SMS + Brand A/Brand B SQL-scope tests: 4/4 PASS using TypeScript transpilation into a temporary test directory and Node's built-in test runner.
- OpenAPI consistency check: PASS (67 operations; no dangling refs).
- TypeScript syntax transpilation: PASS (48 source/test TypeScript files).
- Full TypeScript build: BLOCKED by missing `@types/node` and `@types/pg` in the build environment.
- Full npm test suite: NOT RUN because `tsx` was absent from the build environment.
- Live migration 017, seeded database isolation, provider credentials, and actual SMS delivery: NOT TESTED.
