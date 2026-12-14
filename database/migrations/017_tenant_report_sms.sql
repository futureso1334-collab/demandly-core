BEGIN;

ALTER TABLE public.agent_report_deliveries
  ADD COLUMN IF NOT EXISTS tenant_type text,
  ADD COLUMN IF NOT EXISTS tenant_id uuid;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid='public.agent_report_deliveries'::regclass
      AND contype='c' AND pg_get_constraintdef(oid) ILIKE '%tenant_type%'
  ) THEN
    ALTER TABLE public.agent_report_deliveries
      ADD CONSTRAINT agent_report_deliveries_tenant_type_check
      CHECK (tenant_type IS NULL OR tenant_type IN ('brand','retailer','admin'));
  END IF;
END $$;

-- The queue is tenant-keyed, not recipient-keyed. An admin row is per admin user,
-- so multiple verified admins can each receive the same global admin report.
DO $$
DECLARE c record;
BEGIN
  FOR c IN SELECT conname FROM pg_constraint
    WHERE conrelid='public.agent_report_deliveries'::regclass AND contype='u'
      AND pg_get_constraintdef(oid) ILIKE '%report_kind%period_start%period_end%recipient%'
  LOOP
    EXECUTE format('ALTER TABLE public.agent_report_deliveries DROP CONSTRAINT %I', c.conname);
  END LOOP;
END $$;

DO $$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT schemaname, indexname
    FROM pg_indexes
    WHERE schemaname='public' AND tablename='agent_report_deliveries'
      AND indexdef ILIKE '%UNIQUE%'
      AND (indexdef ILIKE '%(report_kind, period_start, period_end, recipient)%'
        OR (indexdef ILIKE '%(report_kind, period_start, period_end)%' AND indexdef ILIKE '%tenant_type%'))
  LOOP
    EXECUTE format('DROP INDEX IF EXISTS %I.%I', r.schemaname, r.indexname);
  END LOOP;
END $$;

DO $$
DECLARE c record;
BEGIN
  FOR c IN SELECT conname FROM pg_constraint
    WHERE conrelid='public.agent_report_deliveries'::regclass AND contype='c' AND pg_get_constraintdef(oid) ILIKE '%status%'
  LOOP
    EXECUTE format('ALTER TABLE public.agent_report_deliveries DROP CONSTRAINT %I', c.conname);
  END LOOP;
END $$;
ALTER TABLE public.agent_report_deliveries
  ADD CONSTRAINT agent_report_deliveries_status_check
  CHECK (status IN ('queued','sending','sent','failed','skipped','not_configured'));

CREATE UNIQUE INDEX IF NOT EXISTS agent_report_deliveries_tenant_period_uidx
  ON public.agent_report_deliveries(report_kind,tenant_type,tenant_id,period_start,period_end)
  WHERE tenant_type IN ('brand','retailer');
CREATE UNIQUE INDEX IF NOT EXISTS agent_report_deliveries_admin_period_uidx
  ON public.agent_report_deliveries(report_kind,tenant_id,period_start,period_end)
  WHERE tenant_type='admin';
CREATE INDEX IF NOT EXISTS agent_report_deliveries_queue_tenant_idx
  ON public.agent_report_deliveries(next_attempt_at,id)
  WHERE status IN ('queued','failed');

-- Use public.users.phone as the canonical application phone and require it to
-- match the phone that Supabase Auth has actually verified.
CREATE OR REPLACE FUNCTION public._get_verified_phone_for_user(p_user_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, auth
AS $$
  SELECT u.phone
  FROM public.users AS u
  JOIN auth.users AS au ON au.id=u.id
  WHERE u.id=p_user_id
    AND u.phone IS NOT NULL AND btrim(u.phone) <> ''
    AND au.phone=u.phone
    AND au.phone_confirmed_at IS NOT NULL
    AND au.deleted_at IS NULL
  LIMIT 1;
$$;

-- The public user-id lookup is deliberately admin-only. Brand/retailer lookups
-- are constrained by their own tenant table and never accept an arbitrary user id.
CREATE OR REPLACE FUNCTION public.get_user_report_phone(p_user_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, auth
AS $$
  SELECT public._get_verified_phone_for_user(u.id)
  FROM public.users AS u
  WHERE u.id=p_user_id AND u.role='admin'
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.get_brand_report_phone(p_brand_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, auth
AS $$
  SELECT public._get_verified_phone_for_user(b.user_id)
  FROM public.brands AS b
  WHERE b.id=p_brand_id AND b.user_id IS NOT NULL
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.get_retailer_report_phone(p_retailer_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, auth
AS $$
  SELECT public._get_verified_phone_for_user(r.user_id)
  FROM public.retailers AS r
  WHERE r.id=p_retailer_id AND r.user_id IS NOT NULL
  LIMIT 1;
$$;

ALTER FUNCTION public._get_verified_phone_for_user(uuid) OWNER TO postgres;
ALTER FUNCTION public.get_user_report_phone(uuid) OWNER TO postgres;
ALTER FUNCTION public.get_brand_report_phone(uuid) OWNER TO postgres;
ALTER FUNCTION public.get_retailer_report_phone(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public._get_verified_phone_for_user(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public._get_verified_phone_for_user(uuid) FROM demandly_api;
REVOKE ALL ON FUNCTION public.get_user_report_phone(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_brand_report_phone(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_retailer_report_phone(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_user_report_phone(uuid) TO demandly_api;
GRANT EXECUTE ON FUNCTION public.get_brand_report_phone(uuid) TO demandly_api;
GRANT EXECUTE ON FUNCTION public.get_retailer_report_phone(uuid) TO demandly_api;

-- Retire the former email-only recipient functions if they were created earlier.
DROP FUNCTION IF EXISTS public.get_brand_report_email(uuid);
DROP FUNCTION IF EXISTS public.get_retailer_report_email(uuid);

GRANT SELECT, INSERT, UPDATE ON public.agent_report_deliveries TO demandly_api;
GRANT USAGE, SELECT ON SEQUENCE public.agent_report_deliveries_id_seq TO demandly_api;

COMMIT;
