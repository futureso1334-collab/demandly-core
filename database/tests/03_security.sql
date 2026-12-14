\set ON_ERROR_STOP on
BEGIN;
-- The migration creator owns the group role. PostgreSQL 16+ makes SET membership
-- explicit; older supported versions use the pre-16 GRANT form.
DO $$
BEGIN
  IF current_setting('server_version_num')::int >= 160000 THEN
    EXECUTE 'GRANT demandly_app TO CURRENT_USER WITH SET TRUE';
  ELSE
    EXECUTE 'GRANT demandly_app TO CURRENT_USER';
  END IF;
END $$;
SET ROLE demandly_app;
CREATE FUNCTION pg_temp.expect_error(q text, pat text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN EXECUTE q;
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE pat THEN RETURN; END IF;
    RAISE EXCEPTION 'wanted %, got %', pat, SQLERRM;
  END;
  RAISE EXCEPTION 'wanted %, statement succeeded', pat;
END $$;

SELECT pg_temp.expect_error('UPDATE units SET status = ''sold''', 'permission denied%');
SELECT pg_temp.expect_error('INSERT INTO wallet_entries (party, kind, amount_paise) VALUES (''platform'',''adjustment'',1)', 'permission denied%');
SELECT pg_temp.expect_error('UPDATE feature_flags SET enabled = true', 'permission denied%');
SELECT pg_temp.expect_error('SELECT vault_token FROM retailer_kyc', 'permission denied%');
SELECT pg_temp.expect_error(
  'INSERT INTO retailer_kyc (retailer_id, doc_type, vault_token, consent_at)
   SELECT id, ''aadhaar'', ''1234 5678 9012'', now() FROM retailers LIMIT 1', '%violates check constraint%');
-- the app can still sell through the function
SELECT (record_sale(u.qr_code, u.retailer_id, gen_random_uuid(), p.mrp_paise, now())).id
  FROM units u JOIN batches b ON b.id = u.batch_id JOIN products p ON p.id = b.product_id
 WHERE u.status = 'at_retailer' LIMIT 1;
RESET ROLE;
ROLLBACK;
\echo 'PASS 03_security'
