-- Grant the backend API role the least-privilege access needed for partner operations.
BEGIN;
GRANT SELECT,INSERT,UPDATE,DELETE ON partner_retailers TO demandly_api,demandly_app;
GRANT SELECT ON partners TO demandly_api,demandly_app;
GRANT UPDATE(status,commission_bps) ON partners TO demandly_api,demandly_app;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename='partners' AND policyname='demandly_api_access') THEN
    CREATE POLICY demandly_api_access ON partners FOR ALL TO demandly_api USING (true) WITH CHECK (true);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename='partners' AND policyname='demandly_app_access') THEN
    CREATE POLICY demandly_app_access ON partners FOR ALL TO demandly_app USING (true) WITH CHECK (true);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename='partner_retailers' AND policyname='demandly_app_access') THEN
    CREATE POLICY demandly_app_access ON partner_retailers FOR ALL TO demandly_app USING (true) WITH CHECK (true);
  END IF;
END $$;
COMMIT;