-- 014: backend workflow durability. Additive; do not edit released migrations.
ALTER TYPE approval_status ADD VALUE IF NOT EXISTS 'rejected';
ALTER TYPE approval_status ADD VALUE IF NOT EXISTS 'needs_info';
ALTER TABLE outbox ADD COLUMN IF NOT EXISTS max_attempts integer NOT NULL DEFAULT 12 CHECK (max_attempts > 0);
ALTER TABLE outbox ADD COLUMN IF NOT EXISTS last_error text;
ALTER TABLE outbox ADD COLUMN IF NOT EXISTS dead_letter_at timestamptz;
ALTER TABLE webhook_endpoints ADD COLUMN IF NOT EXISTS signing_secret text;
ALTER TABLE webhook_endpoints ADD COLUMN IF NOT EXISTS created_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE export_jobs ADD COLUMN IF NOT EXISTS error_code text;
ALTER TABLE export_jobs ADD COLUMN IF NOT EXISTS expires_at timestamptz;
ALTER TABLE export_jobs ADD COLUMN IF NOT EXISTS started_at timestamptz;
ALTER TABLE export_jobs ADD COLUMN IF NOT EXISTS completed_at timestamptz;
ALTER TABLE uploads ADD COLUMN IF NOT EXISTS expires_at timestamptz;

CREATE TABLE IF NOT EXISTS webhook_delivery_log (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  endpoint_id uuid NOT NULL REFERENCES webhook_endpoints(id) ON DELETE CASCADE,
  event_key text NOT NULL,
  outbox_id uuid REFERENCES outbox(id) ON DELETE SET NULL,
  status text NOT NULL CHECK (status IN ('queued','sent','retrying','dead')),
  response_code integer,
  detail text,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(endpoint_id,event_key)
);
CREATE INDEX IF NOT EXISTS webhook_delivery_log_endpoint_time ON webhook_delivery_log(endpoint_id,created_at DESC);

CREATE TABLE IF NOT EXISTS lender_callback_inbox (
  lender_code text NOT NULL,
  event_id text NOT NULL,
  payload jsonb NOT NULL,
  received_at timestamptz NOT NULL DEFAULT now(),
  processed_at timestamptz,
  processing_error text,
  PRIMARY KEY(lender_code,event_id)
);
CREATE TABLE IF NOT EXISTS partner_payouts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  partner_user_id uuid NOT NULL REFERENCES partners(user_id),
  amount_paise bigint NOT NULL CHECK(amount_paise > 0),
  currency_code text NOT NULL DEFAULT 'INR' REFERENCES currencies(code),
  status text NOT NULL DEFAULT 'requested' CHECK(status IN ('requested','processing','paid','failed','cancelled')),
  provider_ref text UNIQUE,
  requested_at timestamptz NOT NULL DEFAULT now(),
  completed_at timestamptz,
  failure_reason text
);
CREATE INDEX IF NOT EXISTS partner_payouts_partner_time ON partner_payouts(partner_user_id,requested_at DESC);
CREATE TABLE IF NOT EXISTS kyc_review_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  actor_user_id uuid NOT NULL REFERENCES users(id),
  retailer_kyc_id uuid NOT NULL REFERENCES retailer_kyc(id),
  decision text NOT NULL CHECK(decision IN ('submitted','approved','rejected','needs_info')),
  note text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS finance_callback_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  application_id uuid REFERENCES finance_applications(id),
  lender_code text NOT NULL,
  event_id text NOT NULL,
  event_type text NOT NULL,
  payload jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(lender_code,event_id)
);
CREATE INDEX IF NOT EXISTS export_jobs_queue ON export_jobs(created_at) WHERE status='queued';
CREATE INDEX IF NOT EXISTS outbox_dead_letter ON outbox(dead_letter_at) WHERE dead_letter_at IS NOT NULL;

GRANT SELECT,INSERT,UPDATE,DELETE ON webhook_delivery_log,lender_callback_inbox,partner_payouts,kyc_review_events,finance_callback_events TO demandly_app;
GRANT USAGE,SELECT ON SEQUENCE webhook_delivery_log_id_seq,kyc_review_events_id_seq,finance_callback_events_id_seq TO demandly_app;
GRANT UPDATE(signing_secret) ON webhook_endpoints TO demandly_app;
GRANT UPDATE(error_code,expires_at,started_at,completed_at,status,upload_id) ON export_jobs TO demandly_app;
GRANT UPDATE(expires_at) ON uploads TO demandly_app;

-- KYC review stays behind a fixed-search-path SECURITY DEFINER function; the app role
-- can review status without gaining access to the vault token or unrestricted table updates.
GRANT SELECT (last4, upload_id, consent_at) ON retailer_kyc TO demandly_app;
CREATE OR REPLACE FUNCTION review_retailer_kyc(p_actor uuid,p_record uuid,p_decision approval_status,p_note text DEFAULT NULL)
RETURNS retailer_kyc LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE k retailer_kyc;
BEGIN
  IF p_decision NOT IN ('approved','rejected','needs_info') THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  IF NOT EXISTS (SELECT 1 FROM users WHERE id=p_actor AND role='admin') THEN RAISE EXCEPTION 'NOT_ALLOWED'; END IF;
  UPDATE retailer_kyc SET status=p_decision WHERE id=p_record AND status='pending' RETURNING * INTO k;
  IF NOT FOUND THEN RAISE EXCEPTION 'NOT_AVAILABLE'; END IF;
  INSERT INTO kyc_review_events(actor_user_id,retailer_kyc_id,decision,note) VALUES(p_actor,p_record,p_decision::text,p_note);
  RETURN k;
END $$;
REVOKE ALL ON FUNCTION review_retailer_kyc(uuid,uuid,approval_status,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION review_retailer_kyc(uuid,uuid,approval_status,text) TO demandly_app;
ALTER TABLE lender_callback_inbox ADD COLUMN IF NOT EXISTS attempts integer NOT NULL DEFAULT 0;
ALTER TABLE lender_callback_inbox ADD COLUMN IF NOT EXISTS next_attempt_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE lender_callback_inbox ADD COLUMN IF NOT EXISTS claimed_at timestamptz;
CREATE INDEX IF NOT EXISTS lender_callback_due ON lender_callback_inbox(next_attempt_at) WHERE processed_at IS NULL AND processing_error IS NULL;
ALTER TABLE export_jobs DROP CONSTRAINT IF EXISTS export_jobs_status_check;
ALTER TABLE export_jobs ADD CONSTRAINT export_jobs_status_check CHECK (status IN ('queued','processing','done','failed'));
