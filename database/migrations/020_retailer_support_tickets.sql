-- 020: retailer support inbox. Keep this definition aligned with the deployed schema.
BEGIN;

CREATE TABLE IF NOT EXISTS public.retailer_support_tickets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  retailer_id uuid NOT NULL REFERENCES public.retailers(id),
  subject text NOT NULL CHECK (length(trim(subject)) BETWEEN 1 AND 200),
  description text NOT NULL CHECK (length(trim(description)) BETWEEN 1 AND 5000),
  status text NOT NULL DEFAULT 'open'
    CHECK (status IN ('open','in_progress','resolved','closed')),
  priority text NOT NULL DEFAULT 'normal'
    CHECK (priority IN ('low','normal','high','urgent')),
  created_by uuid NOT NULL REFERENCES public.users(id),
  assigned_to uuid REFERENCES public.users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS rst_retailer_created_idx
  ON public.retailer_support_tickets (retailer_id, created_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS rst_status_created_idx
  ON public.retailer_support_tickets (status, created_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS rst_created_by_idx
  ON public.retailer_support_tickets (created_by);
CREATE INDEX IF NOT EXISTS rst_assigned_to_idx
  ON public.retailer_support_tickets (assigned_to);

ALTER TABLE public.retailer_support_tickets ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS demandly_api_access ON public.retailer_support_tickets;
CREATE POLICY demandly_api_access ON public.retailer_support_tickets
  FOR ALL TO demandly_api USING (true) WITH CHECK (true);

REVOKE ALL ON public.retailer_support_tickets FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.retailer_support_tickets TO demandly_app;

CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS rst_updated_at ON public.retailer_support_tickets;
CREATE TRIGGER rst_updated_at
  BEFORE UPDATE ON public.retailer_support_tickets
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

COMMIT;
