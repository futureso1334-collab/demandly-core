\set ON_ERROR_STOP on
-- Synthetic 250k-row probe to make the intended keyset access path measurable.
-- This validates PostgreSQL's planner/index mechanics; production EXPLAIN plans must
-- still be captured against representative production cardinalities.
BEGIN;
CREATE TEMP TABLE demandly_plan_sales (
  retailer_id uuid NOT NULL,
  sold_at timestamptz NOT NULL,
  id bigint NOT NULL,
  price_paise bigint NOT NULL
);
INSERT INTO demandly_plan_sales
SELECT md5((g % 100)::text)::uuid,
       now() - (g || ' seconds')::interval,
       g,
       1000 + (g % 10000)
  FROM generate_series(1, 250000) AS g;
CREATE INDEX demandly_plan_sales_keyset
  ON demandly_plan_sales (retailer_id, sold_at DESC, id DESC);
ANALYZE demandly_plan_sales;
\echo 'EXPLAIN ANALYZE: retailer keyset page (250k generated rows)'
EXPLAIN (ANALYZE, BUFFERS, TIMING OFF)
SELECT id, sold_at, price_paise
  FROM demandly_plan_sales
 WHERE retailer_id = md5('42')::uuid
   AND (sold_at, id) < (now() - interval '100 seconds', 999999999)
 ORDER BY sold_at DESC, id DESC
 LIMIT 50;
ROLLBACK;
\echo 'PASS 07_explain'
