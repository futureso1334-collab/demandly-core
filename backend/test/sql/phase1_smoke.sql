-- Runs the SQL the Phase 1 API issues (same statements, literal values) as a login role in demandly_app,
-- inside one transaction that is rolled back. Checks syntax, column names, grants and money arithmetic.
-- Usage: psql -v ON_ERROR_STOP=1 -h HOST -U demandly_api -d DB -f test/sql/phase1_smoke.sql
\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE
  v_admin uuid; v_bu uuid; v_ru uuid; v_brand uuid; v_shop uuid; v_prod uuid; v_batch jsonb; v_qrs text[];
  v_sale sales; v_n int; v_bal bigint; v_sid uuid; v_res jsonb; v_set settlements; v_row record; v_ok boolean;
  v_req uuid := gen_random_uuid(); v_tok bytea := sha256('refresh-token'::bytea);
  v_phone text := '+9199' || floor(random()*1e8)::int;
BEGIN
  -- auth
  PERFORM create_otp(v_phone, sha256('x'::bytea));
  SELECT verify_otp(v_phone, sha256('wrong'::bytea)) INTO v_ok; ASSERT v_ok = false, 'wrong otp must return false';
  SELECT verify_otp(v_phone, sha256('x'::bytea)) INTO v_ok;     ASSERT v_ok = true,  'right otp must return true';
  SELECT verify_otp(v_phone, sha256('x'::bytea)) INTO v_ok;     ASSERT v_ok = false, 'otp is single use';

  -- register brand + retailer (auth.ts)
  INSERT INTO users (phone, name, role, language) VALUES (v_phone, 'B', 'brand', 'en') RETURNING id INTO v_bu;
  INSERT INTO brands (user_id, name, gstin, fssai_no) VALUES (v_bu, 'Smoke Brand', NULL, NULL) RETURNING id INTO v_brand;
  INSERT INTO users (phone, name, role, language) VALUES (v_phone || '1', 'R', 'retailer', 'te') RETURNING id INTO v_ru;
  INSERT INTO retailers (user_id, shop_name, category, address, pincode, city, lat, lng, shop_photo_url)
    VALUES (v_ru, 'Smoke Shop', 'kirana', '12 Main Rd', '500032', NULL, NULL, NULL, NULL) RETURNING id INTO v_shop;
  INSERT INTO sessions (user_id, token_hash, expires_at) VALUES (v_ru, v_tok, now() + make_interval(secs => 2592000));
  UPDATE sessions SET revoked_at = now() WHERE token_hash = v_tok AND revoked_at IS NULL AND expires_at > now();
  GET DIAGNOSTICS v_n = ROW_COUNT; ASSERT v_n = 1, 'refresh rotation';
  UPDATE sessions SET revoked_at = now() WHERE revoked_at IS NULL AND user_id IN (SELECT user_id FROM sessions WHERE token_hash = v_tok);

  -- admin approvals (admin.ts)
  INSERT INTO users (phone, name, role) VALUES (v_phone || '9', 'A', 'admin') RETURNING id INTO v_admin;
  PERFORM 1 FROM brands b JOIN users u ON u.id = b.user_id WHERE b.status = 'pending';
  UPDATE brands SET status = 'approved' WHERE id = v_brand RETURNING id, name, gstin, fssai_no, status INTO v_row;
  UPDATE retailers SET status = 'approved' WHERE id = v_shop RETURNING id, shop_name, category, pincode, status INTO v_row;
  INSERT INTO audit_log (actor_user_id, action, entity, entity_id, detail) VALUES (v_admin, 'brand.status', 'brands', v_brand::text, '{"to":"approved"}');

  -- catalog (catalog.ts)
  INSERT INTO products AS p (brand_id, sku, name, image_url, mrp_paise, retailer_margin_bps, platform_fee_bps, delivery_fee_paise,
      tax_code, shelf_life_days, min_remaining_days, moq, is_trial_pack, warranty_days, disposal_info)
    VALUES (v_brand, 'S1', 'Smoke Product', NULL, 10000, 2000, 500, 0, NULL, NULL, 0, 1, false, NULL, NULL) RETURNING p.id INTO v_prod;
  SELECT create_batch(gen_random_uuid(), v_brand, v_prod, 'SB1', current_date - 10, current_date + 180, 3) INTO v_batch;
  ASSERT jsonb_array_length(v_batch->'qr_codes') = 3, 'batch qr count';
  SELECT array_agg(x) INTO v_qrs FROM jsonb_array_elements_text(v_batch->'qr_codes') x;
  PERFORM id, product_id, batch_no, mfg_date, expiry_date FROM batches WHERE id = (v_batch->>'batch_id')::uuid;

  -- dispatch / receive (admin.ts, stock.ts), retry with the same request id and args
  SELECT dispatch_units(v_req, v_shop, v_qrs, v_admin) INTO v_res;
  ASSERT v_res->>'status' = 'in_transit', 'dispatch';
  ASSERT dispatch_units(v_req, v_shop, v_qrs, v_admin) = v_res, 'dispatch retry returns same result';
  PERFORM 1 FROM retailers WHERE id = v_shop;
  SELECT receive_units(gen_random_uuid(), v_shop, v_qrs, v_ru) INTO v_res; ASSERT v_res->>'status' = 'at_retailer', 'receive';

  -- stock + unit lookup
  SELECT p.id AS product_id, p.sku, p.name, p.image_url, p.mrp_paise, br.name AS brand_name,
         count(*)::int AS units_left, min(u.received_at) AS oldest_received_at, min(b.expiry_date) AS expiry_date INTO v_row
    FROM units u JOIN batches b ON b.id = u.batch_id JOIN products p ON p.id = b.product_id JOIN brands br ON br.id = p.brand_id
   WHERE u.retailer_id = v_shop AND u.status = 'at_retailer' AND (NULL::uuid IS NULL OR p.id > NULL::uuid)
   GROUP BY p.id, br.name ORDER BY p.id LIMIT 26;
  ASSERT v_row.units_left = 3, 'stock units_left';
  PERFORM u.qr_code, u.status, u.received_at, b.batch_no, b.expiry_date, p.id AS product_id, p.sku, p.name, p.image_url, p.mrp_paise
    FROM units u JOIN batches b ON b.id = u.batch_id JOIN products p ON p.id = b.product_id
   WHERE u.qr_code = v_qrs[1] AND (v_shop::uuid IS NULL OR u.retailer_id = v_shop);

  -- sale (sales.ts) + retry + errors
  SELECT * INTO v_sale FROM record_sale(v_qrs[1], v_shop, v_req, 10000, now());
  ASSERT v_sale.retailer_paise = 2000 AND v_sale.platform_paise = 500 AND v_sale.brand_paise = 7500, 'split';
  ASSERT (SELECT id FROM record_sale(v_qrs[1], v_shop, v_req, 10000, now())) = v_sale.id, 'retry returns same sale';
  BEGIN PERFORM record_sale(v_qrs[1], v_shop, gen_random_uuid(), 10000, now()); ASSERT false, 'should raise';
  EXCEPTION WHEN OTHERS THEN ASSERT SQLERRM = 'ALREADY_SOLD', 'got ' || SQLERRM; END;
  BEGIN PERFORM record_sale(v_qrs[2], v_shop, v_req, 10000, now()); ASSERT false, 'should raise';
  EXCEPTION WHEN OTHERS THEN ASSERT SQLERRM = 'SALE_ID_REUSED', 'got ' || SQLERRM; END;
  BEGIN PERFORM record_sale('DMnope', v_shop, gen_random_uuid(), 10000, now()); ASSERT false, 'should raise';
  EXCEPTION WHEN OTHERS THEN ASSERT SQLERRM = 'UNKNOWN_QR', 'got ' || SQLERRM; END;
  BEGIN PERFORM record_sale(v_qrs[2], v_shop, gen_random_uuid(), 10001, now()); ASSERT false, 'should raise';
  EXCEPTION WHEN OTHERS THEN ASSERT SQLERRM = 'BAD_PRICE', 'got ' || SQLERRM; END;
  SELECT count(*) INTO v_n FROM wallet_entries WHERE sale_id = v_sale.id; ASSERT v_n = 3, 'three wallet entries, once';

  -- fraud flag insert with de-dupe
  FOR i IN 1..2 LOOP
    INSERT INTO fraud_flags (retailer_id, unit_id, kind)
    SELECT v_shop, NULL, 'repeated_invalid_scans' WHERE NOT EXISTS (
      SELECT 1 FROM fraud_flags WHERE retailer_id = v_shop AND kind = 'repeated_invalid_scans' AND created_at > now() - interval '1 hour');
  END LOOP;
  SELECT count(*) INTO v_n FROM fraud_flags WHERE retailer_id = v_shop; ASSERT v_n = 1, 'flag de-duplicated';
  PERFORM count(*)::int FROM sales WHERE retailer_id = v_shop AND sold_at > now() - make_interval(mins => 10);

  -- home (money.ts)
  SELECT coalesce(sum(s.price_paise),0)::bigint INTO v_bal FROM sales s
   WHERE s.retailer_id = v_shop AND s.sold_at >= (date_trunc('day', now() AT TIME ZONE 'Asia/Kolkata') AT TIME ZONE 'Asia/Kolkata')
     AND NOT EXISTS (SELECT 1 FROM sale_reversals r WHERE r.sale_id = s.id);
  ASSERT v_bal = 10000, 'today sales';
  SELECT coalesce(sum(amount_paise),0)::bigint INTO v_bal FROM wallet_entries WHERE party='retailer' AND party_id=v_shop AND currency_code='INR';
  ASSERT v_bal = -8000, 'retailer owes 8000, got ' || v_bal;
  PERFORM count(*)::int FROM units u JOIN batches b ON b.id=u.batch_id WHERE u.retailer_id=v_shop AND u.status='at_retailer' AND b.expiry_date <= (now() AT TIME ZONE 'Asia/Kolkata')::date + 14;
  PERFORM overdue_paise, oldest_unpaid_sale FROM overdue_retailers WHERE retailer_id = v_shop;
  PERFORM id, kind, amount_paise, currency_code, sale_id, settlement_id, created_at FROM wallet_entries
   WHERE party='retailer' AND party_id=v_shop AND currency_code='INR' AND (NULL::bigint IS NULL OR id < NULL::bigint) ORDER BY id DESC LIMIT 26;
  SELECT brand_payable(v_brand, 'INR') INTO v_bal; ASSERT v_bal >= 0, 'brand_payable';

  -- brand dashboard (brand.ts)
  SELECT count(*)::int INTO v_n FROM units u JOIN batches b ON b.id=u.batch_id JOIN products p ON p.id=b.product_id WHERE p.brand_id=v_brand AND u.status='at_retailer';
  ASSERT v_n = 2, 'stocked 2';
  SELECT count(*)::int INTO v_n FROM sales s JOIN units u ON u.id=s.unit_id JOIN batches b ON b.id=u.batch_id JOIN products p ON p.id=b.product_id
   WHERE p.brand_id=v_brand AND s.sold_at > now() - interval '7 days' AND NOT EXISTS (SELECT 1 FROM sale_reversals v WHERE v.sale_id = s.id);
  ASSERT v_n = 1, 'sold_7d 1';
  SELECT p.id AS product_id, p.sku, p.name,
         count(*) FILTER (WHERE u.status='at_retailer')::int AS stocked_units,
         count(s.id) FILTER (WHERE s.sold_at > now() - interval '7 days' AND NOT EXISTS (SELECT 1 FROM sale_reversals v WHERE v.sale_id = s.id))::int AS sold_7d INTO v_row
    FROM products p LEFT JOIN batches b ON b.product_id=p.id LEFT JOIN units u ON u.batch_id=b.id LEFT JOIN sales s ON s.unit_id=u.id
   WHERE p.brand_id=v_brand GROUP BY p.id;
  ASSERT v_row.stocked_units = 2 AND v_row.sold_7d = 1, 'by_product';
  SELECT r.pincode, count(*) FILTER (WHERE u.status='at_retailer')::int AS stocked_units,
         count(s.id) FILTER (WHERE s.sold_at > now() - interval '7 days' AND NOT EXISTS (SELECT 1 FROM sale_reversals v WHERE v.sale_id = s.id))::int AS sold_7d INTO v_row
    FROM units u JOIN batches b ON b.id=u.batch_id JOIN products p ON p.id=b.product_id JOIN retailers r ON r.id=u.retailer_id LEFT JOIN sales s ON s.unit_id=u.id
   WHERE p.brand_id=v_brand GROUP BY r.pincode;
  ASSERT v_row.pincode = '500032' AND v_row.sold_7d = 1, 'by_pincode';

  -- settlements (money.ts): advisory lock, pending-sum guard, create, gateway_ref, list query
  PERFORM pg_advisory_xact_lock(hashtextextended('settle:' || v_shop, 0));
  PERFORM 1 FROM operations WHERE request_id = v_req;
  SELECT coalesce(sum(amount_paise),0)::bigint INTO v_bal FROM settlements WHERE party='retailer' AND party_id=v_shop AND status='pending' AND currency_code='INR' AND created_at > now() - interval '1 hour';
  ASSERT v_bal = 0, 'no pending yet';
  v_req := gen_random_uuid();
  SELECT create_settlement(v_req, 'retailer', v_shop, 8000, 'INR') INTO v_res; v_sid := (v_res->>'settlement_id')::uuid;
  ASSERT create_settlement(v_req, 'retailer', v_shop, 8000, 'INR') = v_res, 'create_settlement retry returns same id';
  BEGIN PERFORM create_settlement(gen_random_uuid(), 'retailer', v_shop, 8001, 'INR'); ASSERT false, 'should raise';
  EXCEPTION WHEN OTHERS THEN ASSERT SQLERRM = 'BAD_AMOUNT', 'got ' || SQLERRM; END;
  UPDATE settlements SET gateway_ref = 'order_smoke_1' WHERE id = v_sid AND gateway_ref IS NULL;
  GET DIAGNOSTICS v_n = ROW_COUNT; ASSERT v_n = 1, 'gateway_ref stored';
  PERFORM id, party, party_id, amount_paise, currency_code, status, gateway_ref, created_at, confirmed_at FROM settlements
   WHERE (NULL::party_type IS NULL OR (party = NULL::party_type AND party_id = NULL::uuid))
     AND (NULL::timestamptz IS NULL OR (created_at, id) < (NULL::timestamptz, NULL::uuid)) ORDER BY created_at DESC, id DESC LIMIT 26;

  -- webhook (webhooks.ts): inbox, confirm, replay, second charge, wrong amount
  INSERT INTO webhook_inbox (provider, event_id, payload) VALUES ('razorpay','evt1','{}') ON CONFLICT DO NOTHING RETURNING 1 INTO v_n;
  GET DIAGNOSTICS v_n = ROW_COUNT; ASSERT v_n = 1, 'first delivery inserted';
  INSERT INTO webhook_inbox (provider, event_id, payload) VALUES ('razorpay','evt1','{}') ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT; ASSERT v_n = 0, 'second delivery is a no-op';
  SELECT id, currency_code INTO v_row FROM settlements WHERE gateway_ref = 'order_smoke_1';
  BEGIN PERFORM confirm_settlement(v_sid, 'pay_a', 100, true); ASSERT false, 'should raise';
  EXCEPTION WHEN OTHERS THEN ASSERT SQLERRM = 'AMOUNT_MISMATCH', 'got ' || SQLERRM; END;
  PERFORM confirm_settlement(v_sid, 'pay_a', 8000, true);
  PERFORM confirm_settlement(v_sid, 'pay_a', 8000, true);                 -- same payment again: no-op
  BEGIN PERFORM confirm_settlement(v_sid, 'pay_b', 8000, true); ASSERT false, 'should raise';
  EXCEPTION WHEN OTHERS THEN ASSERT SQLERRM = 'DUPLICATE_PAYMENT', 'got ' || SQLERRM; END;
  SELECT coalesce(sum(amount_paise),0)::bigint INTO v_bal FROM wallet_entries WHERE party='retailer' AND party_id=v_shop;
  ASSERT v_bal = 0, 'wallet cleared exactly once, got ' || v_bal;
  INSERT INTO audit_log (actor_user_id, action, entity, entity_id, detail) VALUES (NULL, 'webhook.duplicate_payment', 'payments', 'pay_b', '{}');
  INSERT INTO outbox (adapter, dedupe_key, payload) VALUES ('razorpay_refund','refund:pay_b','{"payment_id":"pay_b","amount_paise":8000}') ON CONFLICT (dedupe_key) DO NOTHING;
  SELECT id, adapter, payload, attempts INTO v_row FROM outbox WHERE sent_at IS NULL AND next_attempt_at <= now() AND dedupe_key='refund:pay_b' ORDER BY next_attempt_at LIMIT 1 FOR UPDATE SKIP LOCKED;
  UPDATE outbox SET attempts = attempts + 1, next_attempt_at = now() + make_interval(secs => least(3600, 30 * power(2, attempts)::int)) WHERE id = v_row.id;
  UPDATE outbox SET sent_at = now(), attempts = attempts + 1 WHERE id = v_row.id;

  -- disputes (disputes.ts)
  INSERT INTO disputes (retailer_id, unit_id, reason, photo_url)
    SELECT v_shop, u.id, 'damaged', NULL FROM units u WHERE u.qr_code = v_qrs[2] AND (u.retailer_id = v_shop OR EXISTS (SELECT 1 FROM stock_movements m WHERE m.unit_id = u.id AND m.retailer_id = v_shop))
    RETURNING id INTO v_sid;
  PERFORM d.id, u.qr_code FROM disputes d LEFT JOIN units u ON u.id = d.unit_id
   WHERE (v_shop::uuid IS NULL OR d.retailer_id = v_shop) AND (NULL::timestamptz IS NULL OR (d.created_at, d.id) < (NULL::timestamptz, NULL::uuid)) ORDER BY d.created_at DESC, d.id DESC LIMIT 26;
  UPDATE disputes SET status = 'resolved' WHERE id = v_sid AND status = 'open' RETURNING id INTO v_row;
  GET DIAGNOSTICS v_n = ROW_COUNT; ASSERT v_n = 1, 'dispute resolved';

  -- me
  PERFORM id, name, gstin, fssai_no, status, story, is_local, country_code FROM brands WHERE user_id = v_bu;
  PERFORM id, shop_name, category, address, pincode, city, lat, lng, shop_photo_url, status, hub_id, country_code FROM retailers WHERE user_id = v_ru;
  RAISE NOTICE 'PHASE 1 SQL SMOKE: all assertions passed';
END $$;
ROLLBACK;
