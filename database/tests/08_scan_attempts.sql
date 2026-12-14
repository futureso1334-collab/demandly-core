\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE r uuid; n integer; i integer;
BEGIN
  SELECT id INTO r FROM retailers ORDER BY id LIMIT 1;
  IF r IS NULL THEN RAISE EXCEPTION 'fixture retailer missing'; END IF;
  FOR i IN 1..4 LOOP
    n := record_scan_failure(r, interval '10 minutes');
    IF n <> i THEN RAISE EXCEPTION 'expected durable scan count %, got %', i, n; END IF;
  END LOOP;
  n := record_scan_failure(r, interval '10 minutes');
  IF n <> 5 THEN RAISE EXCEPTION 'expected threshold count 5, got %', n; END IF;
END $$;
ROLLBACK;
\echo 'PASS 08_scan_attempts'
