-- Rider activation is controlled by admin approval, not self-registration.
BEGIN;
GRANT SELECT ON riders TO demandly_api,demandly_app;
GRANT UPDATE(active) ON riders TO demandly_api,demandly_app;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename='riders' AND policyname='demandly_api_access') THEN
    CREATE POLICY demandly_api_access ON riders FOR ALL TO demandly_api USING (true) WITH CHECK (true);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename='riders' AND policyname='demandly_app_access') THEN
    CREATE POLICY demandly_app_access ON riders FOR ALL TO demandly_app USING (true) WITH CHECK (true);
  END IF;
END $$;
COMMIT;