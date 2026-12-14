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
CREATE FUNCTION pg_temp.shop(n int) RETURNS uuid LANGUAGE sql AS
$$ SELECT r.id FROM retailers r JOIN users u ON u.id = r.user_id
    WHERE u.phone = '+91000020' || lpad(n::text, 4, '0') $$;
CREATE FUNCTION pg_temp.bal(r uuid) RETURNS bigint LANGUAGE sql AS
$$ SELECT coalesce(sum(amount_paise), 0)::bigint FROM wallet_entries WHERE party = 'retailer' AND party_id = r $$;

DO $$
DECLARE r uuid; owed bigint; a uuid; b uuid; f uuid; n int;
BEGIN
  -- one open settlement; expiry; late payment after the debt is cleared is refunded
  r := pg_temp.shop(2); owed := -pg_temp.bal(r);
  ASSERT owed > 300, 'seed debt';
  a := (create_settlement(gen_random_uuid(), 'retailer', r, owed) ->> 'settlement_id')::uuid;
  b := (create_settlement(gen_random_uuid(), 'retailer', r, owed) ->> 'settlement_id')::uuid;
  ASSERT a = b, 'same amount reuses the open settlement';
  PERFORM pg_temp.expect_error(format('SELECT create_settlement(%L,%L,%L,%s)',
    gen_random_uuid(), 'retailer', r, owed - 1), 'SETTLEMENT_OPEN');
  UPDATE settlements SET expires_at = now() - interval '1 minute' WHERE id = a;
  PERFORM expire_settlements();
  ASSERT (SELECT status = 'expired' FROM settlements WHERE id = a), 'expired';
  b := (create_settlement(gen_random_uuid(), 'retailer', r, owed) ->> 'settlement_id')::uuid;
  ASSERT a <> b, 'new settlement after expiry';
  PERFORM confirm_settlement(b, 'p2_b', owed, true);
  ASSERT pg_temp.bal(r) = 0 AND NOT EXISTS (SELECT 1 FROM refunds WHERE retailer_id = r), 'cleared, no refund';
  PERFORM confirm_settlement(a, 'p2_a', owed, true);
  PERFORM confirm_settlement(a, 'p2_a', owed, true);
  SELECT count(*) INTO n FROM refunds WHERE retailer_id = r AND amount_paise = owed AND status = 'queued';
  ASSERT n = 1, 'late payment refunded once';
  ASSERT pg_temp.bal(r) = 0, 'balance after refund';
  ASSERT (SELECT count(*) FROM outbox WHERE dedupe_key = 'refund:p2_a') = 1, 'refund queued';
  ASSERT (SELECT count(*) FROM settlement_payments WHERE payment_id IN ('p2_a','p2_b')) = 2, 'both recorded';
  PERFORM pg_temp.expect_error(format('SELECT confirm_settlement(%L,%L,%s,true)', b, 'p2_a', owed), 'PAYMENT_ID_REUSED');

  -- failed refund becomes credit, once
  SELECT id INTO f FROM refunds WHERE payment_id = 'p2_a';
  PERFORM complete_refund(f, NULL, false);
  PERFORM complete_refund(f, NULL, false);
  ASSERT pg_temp.bal(r) = owed, 'credit restored';
  PERFORM pg_temp.expect_error(format('SELECT complete_refund(%L,%L,true)', f, 'rf'), 'NOT_AVAILABLE');

  -- late payment while still owing is credited, not refunded
  r := pg_temp.shop(3); owed := -pg_temp.bal(r);
  a := (create_settlement(gen_random_uuid(), 'retailer', r, owed) ->> 'settlement_id')::uuid;
  UPDATE settlements SET expires_at = now() - interval '1 minute' WHERE id = a;
  PERFORM expire_settlements();
  PERFORM confirm_settlement(a, 'p3', owed, true);
  ASSERT pg_temp.bal(r) = 0 AND NOT EXISTS (SELECT 1 FROM refunds WHERE retailer_id = r), 'late credit';
  ASSERT (SELECT status = 'paid' FROM settlements WHERE id = a), 'paid';

  -- two payments on one settlement: apply what is owed, refund the rest
  r := pg_temp.shop(4); owed := -pg_temp.bal(r);
  a := (create_settlement(gen_random_uuid(), 'retailer', r, owed) ->> 'settlement_id')::uuid;
  PERFORM confirm_settlement(a, 'p4_1', owed - 100, true);
  ASSERT pg_temp.bal(r) = -100, 'partial';
  PERFORM confirm_settlement(a, 'p4_2', 300, true);
  ASSERT pg_temp.bal(r) = 0, 'cleared';
  ASSERT (SELECT amount_paise FROM refunds WHERE payment_id = 'p4_2') = 200, 'excess refunded';
  ASSERT (SELECT sum(c.amount_paise) FROM sale_collections c JOIN sales s ON s.id = c.sale_id
           WHERE s.retailer_id = r) = owed, 'never collect more than owed';
  PERFORM complete_refund((SELECT id FROM refunds WHERE payment_id = 'p4_2'), 'rfnd_4', true);
  ASSERT pg_temp.bal(r) = 0, 'done refund keeps balance';

  -- a late failure never undoes a payment
  PERFORM confirm_settlement(a, 'p4_fail', 300, false);
  ASSERT (SELECT status = 'paid' FROM settlements WHERE id = a), 'still paid';
END $$;
ROLLBACK;
\echo 'PASS 05_settlement'
