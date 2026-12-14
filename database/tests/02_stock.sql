\set ON_ERROR_STOP on
BEGIN;
CREATE FUNCTION pg_temp.expect_error(q text, pat text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN EXECUTE q;
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE pat THEN RETURN; END IF;
    RAISE EXCEPTION 'wanted %, got %', pat, SQLERRM;
  END;
  RAISE EXCEPTION 'wanted %, statement succeeded', pat;
END $$;

DO $$
DECLARE r uuid; r2 uuid; cust uuid; hub uuid; pr uuid; q text[]; free text[]; req uuid := gen_random_uuid();
        a jsonb; b jsonb; ret uuid; tr uuid; ord uuid;
BEGIN
  SELECT x.id INTO r FROM retailers x JOIN users u ON u.id = x.user_id WHERE u.phone = '+910000200011';
  SELECT x.id INTO r2 FROM retailers x JOIN users u ON u.id = x.user_id WHERE u.phone = '+910000200012';
  SELECT id INTO cust FROM users WHERE phone = '+910000000003';
  SELECT id INTO hub FROM hubs LIMIT 1;
  SELECT array_agg(qr_code ORDER BY id) INTO q FROM units WHERE retailer_id = r AND status = 'at_retailer';
  SELECT array_agg(qr_code) INTO free FROM (SELECT qr_code FROM units WHERE status = 'at_brand' ORDER BY id LIMIT 25) x;

  PERFORM pg_temp.expect_error(format('SELECT dispatch_units(%L,%L,%L,NULL)', gen_random_uuid(), r, free), 'STOCK_LIMIT');
  a := dispatch_units(req, r, free[1:2], NULL);
  b := dispatch_units(req, r, free[1:2], NULL);
  ASSERT a = b, 'dispatch retry';
  PERFORM pg_temp.expect_error(format('SELECT dispatch_units(%L,%L,%L,NULL)', req, r, free[3:4]), 'REQUEST_ID_REUSED');
  PERFORM pg_temp.expect_error(format('SELECT receive_units(%L,%L,%L,NULL)', gen_random_uuid(), r2, free[1:2]), 'NOT_IN_TRANSIT_TO_YOU');
  PERFORM receive_units(gen_random_uuid(), r, free[1:2], NULL);

  tr := (transfer_units(gen_random_uuid(), free[3:4], NULL, NULL, hub, NULL, NULL) ->> 'transfer_id')::uuid;
  PERFORM pg_temp.expect_error(format('SELECT dispatch_units(%L,%L,%L,NULL)', gen_random_uuid(), r, free[3:4]), 'NOT_AVAILABLE');
  PERFORM receive_transfer(gen_random_uuid(), tr, NULL);
  ASSERT (SELECT count(*) FROM units WHERE hub_id = hub) = 2, 'at hub';

  ret := (return_units(gen_random_uuid(), r, q[1:1], 'damaged', 'hub', hub, NULL) ->> 'return_id')::uuid;
  PERFORM pg_temp.expect_error(format('SELECT receive_return(%L,%L,%L,NULL)', gen_random_uuid(), ret, 'restock'), 'RESTOCK_NOT_ALLOWED');
  PERFORM receive_return(gen_random_uuid(), ret, 'recycle', NULL);
  ASSERT (SELECT status = 'recycled' FROM units WHERE qr_code = q[1]), 'recycled';

  SELECT b2.product_id INTO pr FROM units u JOIN batches b2 ON b2.id = u.batch_id WHERE u.qr_code = q[2];
  ord := (place_order(gen_random_uuid(), cust, r, 'pickup', NULL,
          jsonb_build_array(jsonb_build_object('product_id', pr, 'qty', 1)), '\x01'::bytea) ->> 'order_id')::uuid;
  PERFORM pg_temp.expect_error(format('SELECT return_units(%L,%L,ARRAY[(SELECT u.qr_code FROM order_items i JOIN units u ON u.id=i.unit_id WHERE i.order_id=%L)],%L,%L,NULL,NULL)',
          gen_random_uuid(), r, ord, 'low_demand', 'brand'), 'UNIT_RESERVED');
  PERFORM pg_temp.expect_error(format('SELECT complete_order_sale(%L,%L,%L::bytea,NULL,now())', gen_random_uuid(), ord, '\x02'), 'BAD_PROOF');
  req := gen_random_uuid();
  a := complete_order_sale(req, ord, '\x01'::bytea, NULL, now());
  b := complete_order_sale(req, ord, '\x01'::bytea, NULL, now());
  ASSERT a = b, 'order sale retry';
  ASSERT (SELECT count(*) FROM order_items WHERE order_id = ord AND status = 'sold') = 1, 'sold';

  ASSERT public_passport(q[2]) ->> 'status' = 'sold', 'passport';
  PERFORM pg_temp.expect_error('DELETE FROM stock_movements', '%append-only%');
END $$;
ROLLBACK;
\echo 'PASS 02_stock'
