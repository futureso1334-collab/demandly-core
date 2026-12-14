\set ON_ERROR_STOP on
BEGIN;
DO $$
BEGIN
  IF to_regclass('public.webhook_delivery_log') IS NULL THEN RAISE EXCEPTION 'missing webhook_delivery_log'; END IF;
  IF to_regclass('public.lender_callback_inbox') IS NULL THEN RAISE EXCEPTION 'missing lender_callback_inbox'; END IF;
  IF to_regclass('public.partner_payouts') IS NULL THEN RAISE EXCEPTION 'missing partner_payouts'; END IF;
  IF to_regclass('public.kyc_review_events') IS NULL THEN RAISE EXCEPTION 'missing kyc_review_events'; END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name='outbox' AND column_name='dead_letter_at') THEN RAISE EXCEPTION 'missing outbox dead-letter support'; END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name='webhook_endpoints' AND column_name='signing_secret') THEN RAISE EXCEPTION 'missing webhook signing secret'; END IF;
  IF to_regprocedure('review_retailer_kyc(uuid,uuid,approval_status,text)') IS NULL THEN RAISE EXCEPTION 'missing guarded KYC review function'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_enum e JOIN pg_type t ON t.oid=e.enumtypid WHERE t.typname='approval_status' AND e.enumlabel='needs_info') THEN RAISE EXCEPTION 'missing KYC needs_info status'; END IF;
END $$;
ROLLBACK;
\echo 'PASS 09_backend_workflows'
