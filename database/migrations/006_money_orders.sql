-- Modules 4, 9, 12: sales with offers, settlements, reversals, orders.
BEGIN;

ALTER TABLE sales ADD COLUMN currency_code text NOT NULL DEFAULT 'INR' REFERENCES currencies(code);
ALTER TABLE wallet_entries ADD COLUMN currency_code text NOT NULL DEFAULT 'INR' REFERENCES currencies(code);
ALTER TABLE settlements ADD COLUMN currency_code text NOT NULL DEFAULT 'INR' REFERENCES currencies(code),
  ADD COLUMN gateway_payment_id text UNIQUE,
  ADD COLUMN confirmed_at timestamptz;
CREATE INDEX ON settlements (party, party_id, status);

-- Same leading columns as before; currency appended.
CREATE OR REPLACE VIEW wallet_balances AS
  SELECT party, party_id, sum(amount_paise)::bigint AS balance_paise, currency_code
  FROM wallet_entries GROUP BY party, party_id, currency_code;

CREATE TABLE sale_discounts (
  sale_id uuid PRIMARY KEY REFERENCES sales(id),
  source text NOT NULL CHECK (source IN ('promotion','price_rule')),
  offer_id uuid NOT NULL,
  discount_paise bigint NOT NULL CHECK (discount_paise > 0),
  funder text NOT NULL CHECK (funder IN ('brand','retailer','platform'))
);
CREATE TABLE sale_reversals (
  sale_id uuid PRIMARY KEY REFERENCES sales(id),
  reason text NOT NULL,
  created_by uuid REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE sale_collections (       -- which retailer money covers which sale
  settlement_id uuid NOT NULL REFERENCES settlements(id),
  sale_id uuid NOT NULL REFERENCES sales(id),
  amount_paise bigint NOT NULL CHECK (amount_paise > 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (settlement_id, sale_id)
);
CREATE TABLE settlement_preferences (
  party party_type NOT NULL CHECK (party <> 'platform'),
  party_id uuid NOT NULL,
  cycle text NOT NULL DEFAULT 'weekly' CHECK (cycle IN ('daily','weekly')),
  weekday int CHECK (weekday BETWEEN 1 AND 7),
  PRIMARY KEY (party, party_id)
);
CREATE TABLE fraud_flags (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  retailer_id uuid REFERENCES retailers(id),
  unit_id uuid REFERENCES units(id),
  kind text NOT NULL,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','confirmed','dismissed')),
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Largest offer the price paid actually honoured (customer paid <= MRP - discount).
CREATE FUNCTION best_offer(p_unit uuid, p_retailer uuid, p_price bigint, p_at timestamptz)
RETURNS TABLE (source text, offer_id uuid, discount bigint, funder text)
LANGUAGE sql STABLE AS $$
  WITH x AS (
    SELECT u.received_at, b.expiry_date, pr.id AS product_id, pr.mrp_paise, r.pincode,
           (p_at AT TIME ZONE c.timezone)::date AS d, c.timezone
      FROM units u JOIN batches b ON b.id = u.batch_id JOIN products pr ON pr.id = b.product_id
      JOIN retailers r ON r.id = p_retailer JOIN countries c ON c.code = r.country_code
     WHERE u.id = p_unit),
  offers AS (
    SELECT 'promotion'::text AS source, m.id AS offer_id, m.discount_paise AS discount, m.funder
      FROM x JOIN promotions m ON m.product_id = x.product_id
     WHERE m.active AND p_at >= m.starts_at AND p_at < m.ends_at
       AND (m.retailer_id IS NULL OR m.retailer_id = p_retailer)
       AND (m.pincode IS NULL OR m.pincode = x.pincode)
       AND (m.budget_paise IS NULL OR m.spent_paise + m.discount_paise <= m.budget_paise)
    UNION ALL
    SELECT 'price_rule', k.id, x.mrp_paise * k.discount_bps / 10000, k.funder
      FROM x JOIN price_rules k ON k.product_id = x.product_id
     WHERE k.active AND (
       (k.kind = 'age_markdown' AND x.d - (x.received_at AT TIME ZONE x.timezone)::date >= k.threshold_days)
       OR (k.kind = 'expiry_markdown' AND x.expiry_date - x.d <= k.threshold_days)))
  SELECT o.source, o.offer_id, o.discount, o.funder FROM offers o, x
   WHERE o.discount > 0 AND p_price <= x.mrp_paise - o.discount
   ORDER BY o.discount DESC, o.offer_id LIMIT 1
$$;

-- Same signature as Phase 1. Without an offer the split is identical to Phase 1.
CREATE OR REPLACE FUNCTION record_sale(
  p_qr text, p_retailer uuid, p_client_sale uuid,
  p_price bigint, p_sold_at timestamptz
) RETURNS sales
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  u units; p products; b batches; s sales;
  v_tz text; v_src text; v_offer uuid; v_funder text; v_d bigint := 0;
  v_base bigint; r_amt bigint; f_amt bigint; b_amt bigint;
BEGIN
  IF p_qr IS NULL OR p_retailer IS NULL OR p_client_sale IS NULL OR p_sold_at IS NULL THEN
    RAISE EXCEPTION 'BAD_REQUEST';
  END IF;
  IF p_price IS NULL OR p_price <= 0 THEN RAISE EXCEPTION 'BAD_PRICE'; END IF;
  -- Serialise retries of one sale id, even if they name different units.
  PERFORM pg_advisory_xact_lock(hashtextextended('sale:' || p_retailer || ':' || p_client_sale, 0));
  SELECT * INTO u FROM units WHERE qr_code = p_qr FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'UNKNOWN_QR'; END IF;

  SELECT * INTO s FROM sales WHERE retailer_id = p_retailer AND client_sale_id = p_client_sale;
  IF FOUND THEN
    IF s.unit_id <> u.id THEN RAISE EXCEPTION 'SALE_ID_REUSED'; END IF;
    RETURN s;
  END IF;

  IF u.status = 'sold' OR EXISTS (SELECT 1 FROM sales WHERE unit_id = u.id) THEN
    RAISE EXCEPTION 'ALREADY_SOLD';
  END IF;
  IF u.status <> 'at_retailer' OR u.retailer_id <> p_retailer THEN
    RAISE EXCEPTION 'NOT_IN_YOUR_STOCK';
  END IF;
  SELECT c.timezone INTO v_tz FROM retailers r JOIN countries c ON c.code = r.country_code
   WHERE r.id = p_retailer AND r.status = 'approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'RETAILER_NOT_APPROVED'; END IF;

  SELECT * INTO b FROM batches WHERE id = u.batch_id;
  IF b.expiry_date < (p_sold_at AT TIME ZONE v_tz)::date THEN RAISE EXCEPTION 'EXPIRED'; END IF;
  SELECT * INTO p FROM products WHERE id = b.product_id;
  IF p_price > p.mrp_paise THEN RAISE EXCEPTION 'BAD_PRICE'; END IF;

  SELECT o.source, o.offer_id, o.discount, o.funder INTO v_src, v_offer, v_d, v_funder
    FROM best_offer(u.id, p_retailer, p_price, p_sold_at) o;
  IF v_src = 'promotion' THEN        -- re-check the budget under a row lock
    UPDATE promotions SET spent_paise = spent_paise + v_d
     WHERE id = v_offer AND (budget_paise IS NULL OR spent_paise + v_d <= budget_paise);
    IF NOT FOUND THEN v_src := NULL; END IF;
  END IF;
  IF v_src IS NULL THEN v_d := 0; v_funder := NULL; END IF;

  v_base := p_price + v_d;
  IF v_funder = 'retailer' THEN
    r_amt := v_base * p.retailer_margin_bps / 10000 - v_d;
    f_amt := v_base * p.platform_fee_bps / 10000 + p.delivery_fee_paise;
    b_amt := p_price - r_amt - f_amt;
  ELSIF v_funder = 'platform' THEN
    r_amt := v_base * p.retailer_margin_bps / 10000;
    b_amt := v_base - r_amt - (v_base * p.platform_fee_bps / 10000 + p.delivery_fee_paise);
    f_amt := p_price - r_amt - b_amt;
  ELSE                               -- brand funded, or no offer (v_d = 0)
    r_amt := v_base * p.retailer_margin_bps / 10000;
    f_amt := p_price * p.platform_fee_bps / 10000 + p.delivery_fee_paise;
    b_amt := p_price - r_amt - f_amt;
  END IF;
  IF r_amt < 0 OR b_amt < 0 OR r_amt > p_price THEN RAISE EXCEPTION 'BAD_PRICE'; END IF;

  INSERT INTO sales (unit_id, retailer_id, client_sale_id, price_paise,
                     retailer_paise, platform_paise, brand_paise, sold_at, currency_code)
  VALUES (u.id, p_retailer, p_client_sale, p_price, r_amt, f_amt, b_amt, p_sold_at, p.currency_code)
  RETURNING * INTO s;
  IF v_d > 0 THEN
    INSERT INTO sale_discounts VALUES (s.id, v_src, v_offer, v_d, v_funder);
  END IF;
  IF p_sold_at > now() + interval '10 minutes' OR p_sold_at < u.received_at - interval '10 minutes' THEN
    INSERT INTO fraud_flags (retailer_id, unit_id, kind) VALUES (p_retailer, u.id, 'suspicious_sale_time');
  END IF;
  -- A counter sale wins over an online reservation: the goods have left the shelf.
  UPDATE order_items SET status = 'lost_to_counter_sale' WHERE unit_id = u.id AND status = 'reserved';
  UPDATE units SET status = 'sold' WHERE id = u.id;

  INSERT INTO wallet_entries (party, party_id, kind, amount_paise, sale_id, currency_code) VALUES
    ('retailer', p_retailer, 'sale_due', -(p_price - r_amt), s.id, p.currency_code),
    ('brand', p.brand_id, 'sale_revenue', b_amt, s.id, p.currency_code),
    ('platform', NULL, 'platform_fee', f_amt, s.id, p.currency_code);
  RETURN s;
END $$;

-- Bundle price is split across units by MRP; no extra offer subsidy applies unless honoured per unit.
CREATE FUNCTION record_bundle_sale(p_request uuid, p_retailer uuid, p_bundle uuid,
  p_qrs text[], p_sold_at timestamptz) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; v_price bigint; v_mrp bigint; v_left bigint; v_share bigint;
  v_n int; v_i int := 0; x record; s sales; v_sales uuid[] := '{}';
BEGIN
  v_res := begin_op(p_request, 'bundle_sale', jsonb_build_array(p_retailer, p_bundle, p_qrs, p_sold_at));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  SELECT price_paise INTO v_price FROM bundles WHERE id = p_bundle AND active;
  IF NOT FOUND THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  PERFORM 1 FROM units WHERE qr_code = ANY(p_qrs) ORDER BY id FOR UPDATE;
  IF EXISTS (
    SELECT 1 FROM (SELECT b.product_id, count(*)::int AS n FROM units u
                     JOIN batches b ON b.id = u.batch_id WHERE u.qr_code = ANY(p_qrs) GROUP BY 1) g
      FULL JOIN (SELECT product_id, qty FROM bundle_items WHERE bundle_id = p_bundle) i USING (product_id)
     WHERE g.n IS DISTINCT FROM i.qty) THEN
    RAISE EXCEPTION 'BUNDLE_MISMATCH';
  END IF;
  SELECT count(*), sum(p.mrp_paise) INTO v_n, v_mrp FROM units u JOIN batches b ON b.id = u.batch_id
    JOIN products p ON p.id = b.product_id WHERE u.qr_code = ANY(p_qrs);
  IF v_n <> cardinality(p_qrs) OR v_price > v_mrp THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  v_left := v_price;
  FOR x IN SELECT u.qr_code, p.mrp_paise FROM units u JOIN batches b ON b.id = u.batch_id
             JOIN products p ON p.id = b.product_id WHERE u.qr_code = ANY(p_qrs) ORDER BY u.id LOOP
    v_i := v_i + 1;
    v_share := CASE WHEN v_i = v_n THEN v_left ELSE v_price * x.mrp_paise / v_mrp END;
    v_left := v_left - v_share;
    s := record_sale(x.qr_code, p_retailer, md5(p_request::text || x.qr_code)::uuid, v_share, p_sold_at);
    v_sales := v_sales || s.id;
  END LOOP;
  RETURN end_op(p_request, jsonb_build_object('sale_ids', v_sales, 'total_paise', v_price));
END $$;

CREATE FUNCTION reverse_sale(p_request uuid, p_sale uuid, p_reason text, p_actor uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; s sales;
BEGIN
  v_res := begin_op(p_request, 'reverse_sale', jsonb_build_array(p_sale, p_reason, p_actor));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  PERFORM set_config('app.user_id', coalesce(p_actor::text, ''), true);
  SELECT * INTO s FROM sales WHERE id = p_sale;
  IF NOT FOUND THEN RAISE EXCEPTION 'UNKNOWN_SALE'; END IF;
  PERFORM 1 FROM units WHERE id = s.unit_id FOR UPDATE;
  IF EXISTS (SELECT 1 FROM sale_reversals WHERE sale_id = p_sale) THEN
    RAISE EXCEPTION 'ALREADY_REVERSED';
  END IF;
  INSERT INTO sale_reversals (sale_id, reason, created_by) VALUES (p_sale, p_reason, p_actor);
  INSERT INTO wallet_entries (party, party_id, kind, amount_paise, sale_id, currency_code)
  SELECT party, party_id, 'adjustment', -amount_paise, sale_id, currency_code
    FROM wallet_entries WHERE sale_id = p_sale AND kind IN ('sale_due','sale_revenue','platform_fee');
  UPDATE promotions m SET spent_paise = m.spent_paise - d.discount_paise
    FROM sale_discounts d WHERE d.sale_id = p_sale AND d.source = 'promotion' AND m.id = d.offer_id;
  UPDATE units SET status = 'returned' WHERE id = s.unit_id;
  RETURN end_op(p_request, jsonb_build_object('sale_id', p_sale, 'reversed', true));
END $$;

-- FIFO: apply the retailer's real money (and claim credits) to its oldest uncollected sales.
CREATE FUNCTION allocate_collections(p_retailer uuid, p_settlement uuid) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE v_avail bigint; v_take bigint; x record;
BEGIN
  SELECT coalesce(sum(amount_paise), 0) INTO v_avail FROM wallet_entries
   WHERE party = 'retailer' AND party_id = p_retailer AND kind IN ('payment','claim_payout');
  v_avail := v_avail - coalesce((SELECT sum(c.amount_paise) FROM sale_collections c
      JOIN sales s ON s.id = c.sale_id
     WHERE s.retailer_id = p_retailer
       AND NOT EXISTS (SELECT 1 FROM sale_reversals v WHERE v.sale_id = s.id)), 0);
  FOR x IN
    SELECT s.id, s.price_paise - s.retailer_paise
           - coalesce((SELECT sum(amount_paise) FROM sale_collections c WHERE c.sale_id = s.id), 0) AS due
      FROM sales s
     WHERE s.retailer_id = p_retailer
       AND NOT EXISTS (SELECT 1 FROM sale_reversals v WHERE v.sale_id = s.id)
     ORDER BY s.sold_at, s.id
  LOOP
    EXIT WHEN v_avail <= 0;
    CONTINUE WHEN x.due <= 0;
    v_take := least(v_avail, x.due);
    INSERT INTO sale_collections (settlement_id, sale_id, amount_paise) VALUES (p_settlement, x.id, v_take);
    v_avail := v_avail - v_take;
  END LOOP;
END $$;

-- What a brand may be paid now: never more than has been collected for its sales.
CREATE FUNCTION brand_payable(p_brand uuid, p_currency text) RETURNS bigint
LANGUAGE sql STABLE AS $$
  WITH bal AS (SELECT coalesce(sum(amount_paise), 0) AS v FROM wallet_entries
                WHERE party = 'brand' AND party_id = p_brand AND currency_code = p_currency),
  col AS (
    SELECT coalesce(sum(s.brand_paise), 0) AS v FROM sales s
      JOIN units u ON u.id = s.unit_id JOIN batches b ON b.id = u.batch_id
      JOIN products p ON p.id = b.product_id
     WHERE p.brand_id = p_brand AND s.currency_code = p_currency
       AND NOT EXISTS (SELECT 1 FROM sale_reversals v WHERE v.sale_id = s.id)
       AND coalesce((SELECT sum(amount_paise) FROM sale_collections c WHERE c.sale_id = s.id), 0)
           >= s.price_paise - s.retailer_paise),
  st AS (
    SELECT coalesce(sum(amount_paise) FILTER (WHERE status = 'pending'), 0) AS pending,
           coalesce(sum(amount_paise) FILTER (WHERE status IN ('pending','paid')), 0) AS committed
      FROM settlements WHERE party = 'brand' AND party_id = p_brand AND currency_code = p_currency)
  SELECT greatest(least(bal.v - st.pending, col.v - st.committed), 0)::bigint FROM bal, col, st
$$;

CREATE FUNCTION create_settlement(p_request uuid, p_party party_type, p_party_id uuid,
  p_amount bigint, p_currency text DEFAULT 'INR') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; v_max bigint; v_id uuid;
BEGIN
  v_res := begin_op(p_request, 'create_settlement',
    jsonb_build_array(p_party, p_party_id, p_amount, p_currency));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  IF p_party = 'retailer' THEN
    PERFORM 1 FROM retailers WHERE id = p_party_id FOR NO KEY UPDATE;
    SELECT greatest(-coalesce(sum(amount_paise), 0), 0) INTO v_max FROM wallet_entries
     WHERE party = 'retailer' AND party_id = p_party_id AND currency_code = p_currency;
  ELSIF p_party = 'brand' THEN
    PERFORM 1 FROM brands WHERE id = p_party_id FOR NO KEY UPDATE;
    v_max := brand_payable(p_party_id, p_currency);
  ELSE
    RAISE EXCEPTION 'BAD_REQUEST';
  END IF;
  IF p_amount IS NULL OR p_amount <= 0 OR p_amount > v_max THEN RAISE EXCEPTION 'BAD_AMOUNT'; END IF;
  INSERT INTO settlements (party, party_id, amount_paise, currency_code)
  VALUES (p_party, p_party_id, p_amount, p_currency) RETURNING id INTO v_id;
  RETURN end_op(p_request, jsonb_build_object('settlement_id', v_id, 'amount_paise', p_amount));
END $$;

-- Call only after the gateway signature is verified. Safe for repeated webhooks.
CREATE FUNCTION confirm_settlement(p_settlement uuid, p_payment_id text, p_amount bigint,
  p_success boolean) RETURNS settlements
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE s settlements;
BEGIN
  IF p_payment_id IS NULL OR p_success IS NULL THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  SELECT * INTO s FROM settlements WHERE id = p_settlement;
  IF NOT FOUND THEN RAISE EXCEPTION 'UNKNOWN_SETTLEMENT'; END IF;
  IF s.party = 'retailer' THEN
    PERFORM 1 FROM retailers WHERE id = s.party_id FOR NO KEY UPDATE;
  END IF;
  SELECT * INTO s FROM settlements WHERE id = p_settlement FOR UPDATE;
  IF s.status = 'paid' THEN
    IF p_success AND s.gateway_payment_id <> p_payment_id THEN
      RAISE EXCEPTION 'DUPLICATE_PAYMENT';   -- second charge: refund it at the gateway
    END IF;
    RETURN s;
  END IF;
  IF NOT p_success THEN
    UPDATE settlements SET status = 'failed' WHERE id = s.id RETURNING * INTO s;
    RETURN s;
  END IF;
  IF p_amount IS DISTINCT FROM s.amount_paise THEN RAISE EXCEPTION 'AMOUNT_MISMATCH'; END IF;
  UPDATE settlements SET status = 'paid', gateway_payment_id = p_payment_id, confirmed_at = now()
   WHERE id = s.id RETURNING * INTO s;
  INSERT INTO wallet_entries (party, party_id, kind, amount_paise, settlement_id, currency_code)
  VALUES (s.party, s.party_id, 'payment',
          CASE WHEN s.party = 'retailer' THEN s.amount_paise ELSE -s.amount_paise END,
          s.id, s.currency_code);
  IF s.party = 'retailer' THEN PERFORM allocate_collections(s.party_id, s.id); END IF;
  RETURN s;
END $$;

CREATE VIEW overdue_retailers AS
  SELECT s.retailer_id, min(s.sold_at) AS oldest_unpaid_sale,
         sum(s.price_paise - s.retailer_paise - coalesce(c.paid, 0))::bigint AS overdue_paise
    FROM sales s
    LEFT JOIN (SELECT sale_id, sum(amount_paise) AS paid FROM sale_collections GROUP BY 1) c
      ON c.sale_id = s.id
   WHERE s.price_paise - s.retailer_paise > coalesce(c.paid, 0)
     AND NOT EXISTS (SELECT 1 FROM sale_reversals v WHERE v.sale_id = s.id)
     AND s.sold_at < now() - make_interval(days => setting_int('settlement.late_days')::int)
   GROUP BY s.retailer_id;

-- 12 Order sale
CREATE FUNCTION place_order(p_request uuid, p_customer uuid, p_retailer uuid, p_fulfilment text,
  p_address text, p_items jsonb, p_otp_hash bytea) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; v_order uuid; i record; v_n int; v_total bigint;
BEGIN
  v_res := begin_op(p_request, 'place_order', jsonb_build_array(
    p_customer, p_retailer, p_fulfilment, p_address, p_items, encode(p_otp_hash, 'hex')));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  PERFORM 1 FROM retailers WHERE id = p_retailer AND status = 'approved' FOR NO KEY UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'RETAILER_NOT_APPROVED'; END IF;
  INSERT INTO orders (customer_user_id, retailer_id, fulfilment, delivery_address, otp_hash)
  VALUES (p_customer, p_retailer, p_fulfilment, p_address, p_otp_hash) RETURNING id INTO v_order;
  FOR i IN SELECT product_id, sum(qty)::int AS qty
             FROM jsonb_to_recordset(p_items) AS t(product_id uuid, qty int) GROUP BY 1 ORDER BY 1 LOOP
    IF i.qty IS NULL OR i.qty < 1 THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
    WITH pick AS (
      SELECT u.id, p.mrp_paise FROM units u JOIN batches b ON b.id = u.batch_id
        JOIN products p ON p.id = b.product_id
       WHERE u.retailer_id = p_retailer AND u.status = 'at_retailer' AND p.id = i.product_id
         AND (b.expiry_date IS NULL OR b.expiry_date > current_date)
         AND NOT EXISTS (SELECT 1 FROM order_items o WHERE o.unit_id = u.id AND o.status = 'reserved')
       ORDER BY b.expiry_date NULLS LAST, u.received_at, u.id
       LIMIT i.qty FOR UPDATE OF u SKIP LOCKED)
    INSERT INTO order_items (order_id, unit_id, price_paise)
    SELECT v_order, id, mrp_paise FROM pick;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n < i.qty THEN RAISE EXCEPTION 'OUT_OF_STOCK'; END IF;
  END LOOP;
  SELECT sum(price_paise) INTO v_total FROM order_items WHERE order_id = v_order;
  IF v_total IS NULL THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  UPDATE orders SET total_paise = v_total WHERE id = v_order;
  RETURN end_op(p_request, jsonb_build_object('order_id', v_order, 'total_paise', v_total));
END $$;

CREATE FUNCTION cancel_order(p_request uuid, p_order uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; o orders;
BEGIN
  v_res := begin_op(p_request, 'cancel_order', jsonb_build_array(p_order));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  SELECT * INTO o FROM orders WHERE id = p_order FOR UPDATE;
  IF NOT FOUND OR o.status IN ('completed','cancelled') THEN RAISE EXCEPTION 'NOT_AVAILABLE'; END IF;
  UPDATE order_items SET status = 'released' WHERE order_id = p_order AND status = 'reserved';
  UPDATE orders SET status = 'cancelled' WHERE id = p_order;
  RETURN end_op(p_request, jsonb_build_object('order_id', p_order, 'status', 'cancelled'));
END $$;

CREATE FUNCTION complete_order_sale(p_request uuid, p_order uuid, p_otp_hash bytea,
  p_proof_upload uuid, p_sold_at timestamptz) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; o orders; x record; s sales; v_sales uuid[] := '{}';
BEGIN
  v_res := begin_op(p_request, 'order_sale', jsonb_build_array(
    p_order, encode(p_otp_hash, 'hex'), p_proof_upload, p_sold_at));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  SELECT * INTO o FROM orders WHERE id = p_order FOR UPDATE;
  IF NOT FOUND OR o.status IN ('completed','cancelled') THEN RAISE EXCEPTION 'NOT_AVAILABLE'; END IF;
  IF p_proof_upload IS NULL AND (o.otp_hash IS NULL OR p_otp_hash IS DISTINCT FROM o.otp_hash) THEN
    RAISE EXCEPTION 'BAD_PROOF';
  END IF;
  PERFORM 1 FROM units WHERE id IN (SELECT unit_id FROM order_items WHERE order_id = p_order)
   ORDER BY id FOR UPDATE;
  IF EXISTS (SELECT 1 FROM order_items WHERE order_id = p_order AND status <> 'reserved') THEN
    RAISE EXCEPTION 'ORDER_CHANGED';
  END IF;
  FOR x IN SELECT i.id, i.price_paise, u.qr_code FROM order_items i JOIN units u ON u.id = i.unit_id
            WHERE i.order_id = p_order ORDER BY u.id LOOP
    UPDATE order_items SET status = 'sold' WHERE id = x.id;
    s := record_sale(x.qr_code, o.retailer_id, x.id, x.price_paise, p_sold_at);
    v_sales := v_sales || s.id;
  END LOOP;
  UPDATE orders SET status = 'completed', proof_upload_id = p_proof_upload WHERE id = p_order;
  RETURN end_op(p_request, jsonb_build_object('order_id', p_order, 'sale_ids', v_sales));
END $$;

COMMIT;
