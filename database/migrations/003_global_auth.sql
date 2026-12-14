-- Global settings, auth, files, notifications, idempotency.
BEGIN;

CREATE TABLE currencies (
  code text PRIMARY KEY CHECK (code ~ '^[A-Z]{3}$'),
  minor_digits int NOT NULL DEFAULT 2 CHECK (minor_digits BETWEEN 0 AND 4)
);
CREATE TABLE countries (
  code text PRIMARY KEY CHECK (code ~ '^[A-Z]{2}$'),
  name text NOT NULL,
  currency_code text NOT NULL REFERENCES currencies(code),
  timezone text NOT NULL
);
INSERT INTO currencies VALUES ('INR', 2);
INSERT INTO countries VALUES ('IN', 'India', 'INR', 'Asia/Kolkata');

CREATE TABLE tax_rates (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  country_code text NOT NULL REFERENCES countries(code),
  tax_code text NOT NULL,           -- HSN/SAC or local code
  rate_bps int NOT NULL CHECK (rate_bps BETWEEN 0 AND 10000),
  valid_from date NOT NULL,
  UNIQUE (country_code, tax_code, valid_from)
);

CREATE TABLE settings (
  key text PRIMARY KEY,
  value jsonb NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO settings (key, value) VALUES
  ('router.stale_days', '7'), ('router.cost_move_paise', '1500'),
  ('router.cost_return_paise', '2500'), ('router.cost_donate_paise', '1000'),
  ('router.cost_recycle_paise', '800'), ('stock.default_limit_units', '30'),
  ('risk.monthly_cap_paise', '100000'), ('settlement.late_days', '7');

CREATE TABLE feature_flags (key text PRIMARY KEY, enabled boolean NOT NULL DEFAULT false);
INSERT INTO feature_flags (key) VALUES ('finance'), ('risk_pool'), ('einvoicing');

CREATE FUNCTION setting_int(p_key text) RETURNS bigint LANGUAGE sql STABLE AS
$$ SELECT (value #>> '{}')::bigint FROM settings WHERE key = p_key $$;

CREATE FUNCTION require_feature() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM feature_flags WHERE key = TG_ARGV[0] AND enabled) THEN
    RAISE EXCEPTION 'FEATURE_DISABLED';
  END IF;
  RETURN NEW;
END $$;

-- 12 digits, optionally grouped in fours: the shape of an Aadhaar number.
CREATE FUNCTION contains_aadhaar(p text) RETURNS boolean LANGUAGE sql IMMUTABLE AS
$$ SELECT coalesce(p ~ '(^|[^0-9])[0-9]{4}[ -]?[0-9]{4}[ -]?[0-9]{4}($|[^0-9])', false) $$;

ALTER TABLE users ADD COLUMN country_code text NOT NULL DEFAULT 'IN' REFERENCES countries(code);

CREATE TABLE uploads (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_user_id uuid NOT NULL REFERENCES users(id),
  storage_key text NOT NULL UNIQUE,
  content_type text NOT NULL,
  is_private boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE otp_challenges (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  phone text NOT NULL,
  code_hash bytea NOT NULL,         -- backend sends an HMAC, never the code
  expires_at timestamptz NOT NULL,
  attempts int NOT NULL DEFAULT 0 CHECK (attempts BETWEEN 0 AND 5),
  consumed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON otp_challenges (phone, created_at DESC);

CREATE TABLE sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id),
  token_hash bytea NOT NULL UNIQUE,
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE FUNCTION create_otp(p_phone text, p_hash bytea) RETURNS uuid
LANGUAGE plpgsql AS $$
DECLARE v_id uuid;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('otp:' || p_phone, 0));
  IF (SELECT count(*) FROM otp_challenges
       WHERE phone = p_phone AND created_at > now() - interval '1 hour') >= 5 THEN
    RAISE EXCEPTION 'OTP_RATE_LIMIT';
  END IF;
  INSERT INTO otp_challenges (phone, code_hash, expires_at)
  VALUES (p_phone, p_hash, now() + interval '5 minutes') RETURNING id INTO v_id;
  RETURN v_id;
END $$;

-- Returns false instead of raising so the attempt counter is kept.
CREATE FUNCTION verify_otp(p_phone text, p_hash bytea) RETURNS boolean
LANGUAGE plpgsql AS $$
DECLARE c otp_challenges;
BEGIN
  SELECT * INTO c FROM otp_challenges WHERE phone = p_phone
   ORDER BY created_at DESC, id LIMIT 1 FOR UPDATE;
  IF NOT FOUND OR c.consumed_at IS NOT NULL OR c.expires_at < now() OR c.attempts >= 5 THEN
    RETURN false;
  END IF;
  IF c.code_hash <> p_hash THEN
    UPDATE otp_challenges SET attempts = attempts + 1 WHERE id = c.id;
    RETURN false;
  END IF;
  UPDATE otp_challenges SET consumed_at = now() WHERE id = c.id;
  RETURN true;
END $$;

CREATE TABLE notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id),
  kind text NOT NULL,
  params jsonb NOT NULL DEFAULT '{}',   -- rendered in the user's language
  channel text NOT NULL DEFAULT 'in_app' CHECK (channel IN ('in_app','push','sms','whatsapp')),
  read_at timestamptz,
  sent_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON notifications (user_id, created_at DESC);

CREATE TABLE translations (
  key text NOT NULL,
  language text NOT NULL CHECK (language IN ('te','hi','en')),
  text text NOT NULL,
  PRIMARY KEY (key, language)
);

-- Idempotency for every multi-row operation.
CREATE TABLE operations (
  request_id uuid PRIMARY KEY,
  op text NOT NULL,
  args jsonb NOT NULL,
  result jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE FUNCTION begin_op(p_request uuid, p_op text, p_args jsonb) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE o operations;
BEGIN
  IF p_request IS NULL THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  INSERT INTO operations (request_id, op, args) VALUES (p_request, p_op, p_args)
  ON CONFLICT (request_id) DO NOTHING;
  IF FOUND THEN RETURN NULL; END IF;
  SELECT * INTO o FROM operations WHERE request_id = p_request;
  IF o.op <> p_op OR o.args <> p_args THEN RAISE EXCEPTION 'REQUEST_ID_REUSED'; END IF;
  RETURN o.result;
END $$;

CREATE FUNCTION end_op(p_request uuid, p_result jsonb) RETURNS jsonb
LANGUAGE plpgsql AS $$
BEGIN
  UPDATE operations SET result = p_result WHERE request_id = p_request;
  RETURN p_result;
END $$;

COMMIT;
