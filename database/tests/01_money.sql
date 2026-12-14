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
DECLARE r uuid; br uuid; pr uuid; mrp bigint; q text[]; s sales; s2 sales;
        cid uuid := gen_random_uuid(); st uuid; owed bigint; n int;
BEGIN
  SELECT x.id INTO r FROM retailers x JOIN users u ON u.id = x.user_id WHERE u.phone = '+910000200001';
  SELECT array_agg(u.qr_code ORDER BY u.id) INTO q FROM units u WHERE u.retailer_id = r AND u.status = 'at_retailer';
  SELECT p.id, p.brand_id, p.mrp_paise INTO pr, br, mrp FROM units u JOIN batches b ON b.id = u.batch_id
    JOIN products p ON p.id = b.product_id WHERE u.qr_code = q[1];

  -- sale: retry safe, never twice, balanced
  s := record_sale(q[1], r, cid, mrp, now());
  s2 := record_sale(q[1], r, cid, mrp, now());
  ASSERT s.id = s2.id, 'retry must return the same sale';
  PERFORM pg_temp.expect_error(format('SELECT record_sale(%L,%L,%L,%s,now())', q[1], r, gen_random_uuid(), mrp), 'ALREADY_SOLD');
  PERFORM pg_temp.expect_error(format('SELECT record_sale(%L,%L,%L,%s,now())', q[2], r, cid, mrp), 'SALE_ID_REUSED');
  PERFORM pg_temp.expect_error(format('SELECT record_sale(%L,%L,%L,%s,now())', q[2], r, gen_random_uuid(), mrp + 1), 'BAD_PRICE');
  ASSERT (SELECT sum(amount_paise) FROM wallet_entries WHERE sale_id = s.id) = 0, 'sale entries must sum to zero';
  ASSERT s.retailer_paise = mrp * 2000 / 10000, 'margin';
  PERFORM pg_temp.expect_error('UPDATE wallet_entries SET amount_paise = 0', '%append-only%');
  PERFORM pg_temp.expect_error('DELETE FROM sales', '%append-only%');

  -- brand-funded promotion
  INSERT INTO promotions (brand_id, product_id, name, discount_paise, starts_at, ends_at)
  VALUES (br, pr, 'test', 500, now() - interval '1 hour', now() + interval '1 hour');
  s2 := record_sale(q[2], r, gen_random_uuid(), mrp - 500, now());
  ASSERT s2.retailer_paise = mrp * 2000 / 10000, 'retailer margin protected';
  ASSERT s2.retailer_paise + s2.platform_paise + s2.brand_paise = s2.price_paise, 'split';
  ASSERT (SELECT discount_paise FROM sale_discounts WHERE sale_id = s2.id) = 500, 'discount recorded';

  -- reversal
  PERFORM reverse_sale(gen_random_uuid(), s2.id, 'test', NULL);
  ASSERT (SELECT sum(amount_paise) FROM wallet_entries WHERE sale_id = s2.id AND party = 'retailer') = 0, 'reversed';
  PERFORM pg_temp.expect_error(format('SELECT reverse_sale(%L,%L,%L,NULL)', gen_random_uuid(), s2.id, 'x'), 'ALREADY_REVERSED');

  -- settlement: no overpayment, no double payment
  SELECT -balance_paise INTO owed FROM wallet_balances WHERE party = 'retailer' AND party_id = r;
  PERFORM pg_temp.expect_error(format('SELECT create_settlement(%L,%L,%L,%s)', gen_random_uuid(), 'retailer', r, owed + 1), 'BAD_AMOUNT');
  ASSERT brand_payable(br, 'INR') = 0, 'nothing collected yet';
  st := (create_settlement(gen_random_uuid(), 'retailer', r, owed) ->> 'settlement_id')::uuid;
  PERFORM confirm_settlement(st, 'pay_1', owed, true);
  PERFORM confirm_settlement(st, 'pay_1', owed, true);
  SELECT count(*) INTO n FROM wallet_entries WHERE settlement_id = st;
  ASSERT n = 1, 'one payment entry';
  ASSERT (SELECT balance_paise FROM wallet_balances WHERE party = 'retailer' AND party_id = r) = 0, 'cleared';
  owed := brand_payable(br, 'INR');
  ASSERT owed > 0, 'brand now payable';
  PERFORM pg_temp.expect_error(format('SELECT create_settlement(%L,%L,%L,%s)', gen_random_uuid(), 'brand', br, owed + 1), 'BAD_AMOUNT');
  PERFORM create_settlement(gen_random_uuid(), 'brand', br, owed);
  ASSERT brand_payable(br, 'INR') = 0, 'pending payout reserves funds';

  PERFORM pg_temp.expect_error(format('SELECT charge_risk_contribution(%L,current_date,100)', r), 'FEATURE_DISABLED');
END $$;
ROLLBACK;
\echo 'PASS 01_money'
