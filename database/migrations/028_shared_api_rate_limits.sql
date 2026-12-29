-- Shared, atomic API rate-limit counters for multi-instance Render deployments.
BEGIN;
CREATE TABLE IF NOT EXISTS public.api_rate_limits (
  bucket_key text PRIMARY KEY,
  window_started_at timestamptz NOT NULL,
  hit_count integer NOT NULL CHECK (hit_count >= 1),
  expires_at timestamptz NOT NULL
);
CREATE INDEX IF NOT EXISTS api_rate_limits_expires_at_idx
  ON public.api_rate_limits (expires_at);
ALTER TABLE public.api_rate_limits ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS demandly_api_manage_rate_limits ON public.api_rate_limits;
CREATE POLICY demandly_api_manage_rate_limits
  ON public.api_rate_limits
  FOR ALL TO demandly_api
  USING (true)
  WITH CHECK (true);
REVOKE ALL ON public.api_rate_limits FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.api_rate_limits TO demandly_api;
COMMIT;
