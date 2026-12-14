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

-- Claims cannot be attached to another retailer's unit and decisions require an admin.
DO $$
DECLARE r1 uuid; r2 uuid; u uuid; actor uuid; up uuid; c uuid;
BEGIN
  UPDATE feature_flags SET enabled = true WHERE key = 'risk_pool';
  SELECT id, user_id INTO r1, actor FROM retailers ORDER BY id LIMIT 1;
  SELECT id INTO r2 FROM retailers WHERE id <> r1 ORDER BY id LIMIT 1;
  SELECT id INTO u FROM units WHERE retailer_id = r1 AND status = 'at_retailer' ORDER BY id LIMIT 1;
  INSERT INTO uploads (owner_user_id, storage_key, content_type)
  VALUES (actor, 'hardening-claim-proof', 'image/jpeg') RETURNING id INTO up;
  PERFORM pg_temp.expect_error(format(
    'INSERT INTO claims (retailer_id, unit_id, kind, photo_upload_id, amount_paise) VALUES (%L,%L,%L,%L,100)',
    r2, u, 'damaged', up), 'NOT_IN_YOUR_STOCK');
  INSERT INTO claims (retailer_id, unit_id, kind, photo_upload_id, amount_paise)
  VALUES (r1, u, 'damaged', up, 100) RETURNING id INTO c;
  PERFORM pg_temp.expect_error(format('SELECT reject_claim(%L,%L)', c, actor), 'NOT_ALLOWED');
  PERFORM pg_temp.expect_error(format('SELECT approve_claim(%L,%L,50,%L)',
    gen_random_uuid(), c, actor), 'NOT_ALLOWED');
END $$;

-- Bundle allocation must preserve integer-paise totals and each sale split.
DO $$
DECLARE r uuid; u text; pr uuid; mrp bigint; bun uuid; res jsonb; sid uuid;
BEGIN
  SELECT x.id INTO r FROM retailers x ORDER BY x.id LIMIT 1;
  SELECT un.qr_code, p.id, p.mrp_paise INTO u, pr, mrp
    FROM units un JOIN batches b ON b.id = un.batch_id JOIN products p ON p.id = b.product_id
   WHERE un.retailer_id = r AND un.status = 'at_retailer'
   ORDER BY un.id OFFSET 1 LIMIT 1;
  INSERT INTO bundles (name, price_paise) VALUES ('hardening numeric probe', mrp)
  RETURNING id INTO bun;
  INSERT INTO bundle_items (bundle_id, product_id, qty) VALUES (bun, pr, 1);
  res := record_bundle_sale(gen_random_uuid(), r, bun, ARRAY[u], now());
  sid := (res -> 'sale_ids' ->> 0)::uuid;
  ASSERT (SELECT price_paise = mrp AND
                 retailer_paise + platform_paise + brand_paise = price_paise
            FROM sales WHERE id = sid), 'bundle sale paise split must reconcile';
  PERFORM assert_wallet_balances_reconciled();
END $$;

-- Proof upload must belong to the customer on the order.
DO $$
DECLARE r uuid; cust uuid; pr uuid; other uuid; up uuid; ord uuid;
BEGIN
  SELECT id INTO r FROM retailers ORDER BY id OFFSET 1 LIMIT 1;
  SELECT id INTO cust FROM users WHERE role = 'customer' LIMIT 1;
  SELECT id INTO other FROM users WHERE role = 'admin' LIMIT 1;
  SELECT p.id INTO pr FROM units u JOIN batches b ON b.id = u.batch_id
    JOIN products p ON p.id = b.product_id
   WHERE u.retailer_id = r AND u.status = 'at_retailer' ORDER BY u.id LIMIT 1;
  INSERT INTO uploads (owner_user_id, storage_key, content_type)
  VALUES (other, 'hardening-wrong-proof', 'image/jpeg') RETURNING id INTO up;
  ord := (place_order(gen_random_uuid(), cust, r, 'pickup', NULL,
          jsonb_build_array(jsonb_build_object('product_id', pr, 'qty', 1)),
          decode('01', 'hex')) ->> 'order_id')::uuid;
  PERFORM pg_temp.expect_error(format(
    'SELECT complete_order_sale(%L,%L,%L,%L,now())',
    gen_random_uuid(), ord, NULL, up), 'BAD_PROOF');
END $$;

-- A NULL OTP hash must not authenticate or consume the active challenge.
DO $$
DECLARE v_phone text := '+919999999991'; v_id uuid;
BEGIN
  v_id := create_otp(v_phone, decode('010203', 'hex'));
  ASSERT verify_otp(v_phone, NULL) = false, 'NULL OTP hash must fail';
  ASSERT (SELECT consumed_at IS NULL AND attempts = 0 FROM otp_challenges WHERE id = v_id),
    'NULL OTP must not consume or count as a bad attempt';
  ASSERT verify_otp(v_phone, decode('010203', 'hex')) = true, 'valid OTP must still work';
  ASSERT verify_otp(v_phone, decode('010203', 'hex')) = false, 'OTP is single use';
END $$;

-- Snapshot must reflect every inserted ledger row in the same transaction.
DO $$
DECLARE v_retailer uuid; v_before bigint; v_after bigint;
BEGIN
  SELECT id INTO v_retailer FROM retailers ORDER BY id LIMIT 1;
  SELECT coalesce(balance_paise, 0) INTO v_before FROM wallet_balances
   WHERE party = 'retailer' AND party_id = v_retailer AND currency_code = 'INR';
  INSERT INTO wallet_entries (party, party_id, kind, amount_paise, currency_code)
  VALUES ('retailer', v_retailer, 'adjustment', 17, 'INR');
  SELECT balance_paise INTO v_after FROM wallet_balances
   WHERE party = 'retailer' AND party_id = v_retailer AND currency_code = 'INR';
  ASSERT v_after = coalesce(v_before, 0) + 17, 'balance view updates transactionally';
  PERFORM assert_wallet_balances_reconciled();
END $$;

-- The app may read balances/settings but cannot alter financial controls or snapshots.
DO $$
BEGIN
  IF has_table_privilege('demandly_app', 'wallet_balance_accounts', 'UPDATE') THEN
    RAISE EXCEPTION 'app must not update wallet snapshots';
  END IF;
  IF has_table_privilege('demandly_app', 'settings', 'UPDATE') THEN
    RAISE EXCEPTION 'app must not update system settings';
  END IF;
  IF has_table_privilege('demandly_app', 'otp_challenges', 'INSERT')
     OR has_table_privilege('demandly_app', 'otp_challenges', 'UPDATE')
     OR has_table_privilege('demandly_app', 'operations', 'INSERT')
     OR has_table_privilege('demandly_app', 'operations', 'UPDATE') THEN
    RAISE EXCEPTION 'app must use OTP/idempotency functions, not direct table writes';
  END IF;
END $$;

ROLLBACK;
\echo 'PASS 06_hardening'
