-- Email-first authentication identity and single-use OTP challenges.
ALTER TABLE public.users ALTER COLUMN phone DROP NOT NULL;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS email text;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS google_sub text;
CREATE UNIQUE INDEX IF NOT EXISTS users_email_lower_unique
  ON public.users (lower(email)) WHERE email IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS users_google_sub_unique
  ON public.users (google_sub) WHERE google_sub IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.email_otp_challenges (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email text NOT NULL,
  code_hash bytea NOT NULL,
  expires_at timestamptz NOT NULL,
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts BETWEEN 0 AND 5),
  consumed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS email_otp_challenges_email_created_idx
  ON public.email_otp_challenges (lower(email), created_at DESC);

CREATE TABLE IF NOT EXISTS public.email_otp_rate_limits (
  key_hash text PRIMARY KEY,
  window_started_at timestamptz NOT NULL DEFAULT now(),
  request_count integer NOT NULL DEFAULT 1,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.email_otp_challenges ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.email_otp_rate_limits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.email_otp_challenges, public.email_otp_rate_limits FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.email_otp_challenges, public.email_otp_rate_limits TO demandly_api;

CREATE TABLE IF NOT EXISTS public.google_oauth_states (
  state_hash bytea PRIMARY KEY,
  expires_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.google_oauth_states ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.google_oauth_states FROM anon, authenticated;
GRANT SELECT, INSERT, DELETE ON public.google_oauth_states TO demandly_api;

CREATE POLICY email_otp_challenges_backend ON public.email_otp_challenges
  FOR ALL TO demandly_api USING (true) WITH CHECK (true);
CREATE POLICY email_otp_rate_limits_backend ON public.email_otp_rate_limits
  FOR ALL TO demandly_api USING (true) WITH CHECK (true);
CREATE POLICY google_oauth_states_backend ON public.google_oauth_states
  FOR ALL TO demandly_api USING (true) WITH CHECK (true);
