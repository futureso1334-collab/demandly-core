-- 011: balance snapshots, numeric-safe money splits, bounded maintenance and guardrails.
-- Additive only: previously applied migrations remain immutable.
BEGIN;

-- Per-party, per-currency, per-entry-kind balances are updated in the same transaction
-- as each immutable ledger entry. The kind dimension supports collection allocation
-- without rescanning the complete ledger.
DROP VIEW wallet_balances;
CREATE TABLE wallet_balance_accounts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  party party_type NOT NULL,
  party_id uuid,
  currency_code text NOT NULL REFERENCES currencies(code),
  kind entry_kind NOT NULL,
  balance_paise bigint NOT NULL DEFAULT 0,
  CONSTRAINT wallet_balance_accounts_party_check
    CHECK ((party = 'platform') = (party_id IS NULL)),
  CONSTRAINT wallet_balance_accounts_key
    UNIQUE NULLS NOT DISTINCT (party, party_id, currency_code, kind)
);

INSERT INTO wallet_balance_accounts (party, party_id, currency_code, kind, balance_paise)
SELECT party, party_id, currency_code, kind, sum(amount_paise)::bigint
  FROM wallet_entries
 GROUP BY party, party_id, currency_code, kind;

CREATE FUNCTION maintain_wallet_balance() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  INSERT INTO wallet_balance_accounts (party, party_id, currency_code, kind, balance_paise)
  VALUES (NEW.party, NEW.party_id, NEW.currency_code, NEW.kind, NEW.amount_paise)
  ON CONFLICT ON CONSTRAINT wallet_balance_accounts_key
  DO UPDATE SET balance_paise =
    wallet_balance_accounts.balance_paise + EXCLUDED.balance_paise;
  RETURN NEW;
END $$;

CREATE TRIGGER wallet_entries_balance
AFTER INSERT ON wallet_entries
FOR EACH ROW EXECUTE FUNCTION maintain_wallet_balance();

CREATE VIEW wallet_balances AS
SELECT party, party_id, sum(balance_paise)::bigint AS balance_paise, currency_code
  FROM wallet_balance_accounts
 GROUP BY party, party_id, currency_code;

CREATE VIEW wallet_balance_reconciliation AS
WITH ledger AS (
  SELECT party, party_id, currency_code, kind, sum(amount_paise)::bigint AS balance_paise
    FROM wallet_entries GROUP BY party, party_id, currency_code, kind
), snap AS (
  SELECT party, party_id, currency_code, kind, balance_paise
    FROM wallet_balance_accounts
)
SELECT coalesce(l.party, s.party) AS party,
       coalesce(l.party_id, s.party_id) AS party_id,
       coalesce(l.currency_code, s.currency_code) AS currency_code,
       coalesce(l.kind, s.kind) AS kind,
       coalesce(l.balance_paise, 0)::bigint AS ledger_paise,
       coalesce(s.balance_paise, 0)::bigint AS snapshot_paise,
       (coalesce(s.balance_paise, 0) - coalesce(l.balance_paise, 0))::bigint AS difference_paise
  FROM ledger l FULL OUTER JOIN snap s
    ON l.party = s.party
   AND l.party_id IS NOT DISTINCT FROM s.party_id
   AND l.currency_code = s.currency_code
   AND l.kind = s.kind;

CREATE FUNCTION assert_wallet_balances_reconciled() RETURNS void
LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
DECLARE v_bad bigint;
BEGIN
  SELECT count(*) INTO v_bad FROM wallet_balance_reconciliation WHERE difference_paise <> 0;
  IF v_bad <> 0 THEN
    RAISE EXCEPTION 'WALLET_BALANCE_DRIFT: % account(s) differ from the ledger', v_bad;
  END IF;
END $$;

-- The ledger is append-only; app code may read the compact balance view, never mutate
-- the derived snapshot directly.
REVOKE ALL ON wallet_balance_accounts FROM PUBLIC, demandly_app;
CREATE VIEW settlement_monitoring AS
SELECT party, party_id, status, expires_at
  FROM settlements WHERE party = 'retailer';
CREATE VIEW outbox_monitoring AS
SELECT next_attempt_at, sent_at FROM outbox WHERE sent_at IS NULL;
CREATE VIEW otp_monitoring AS
SELECT right(phone, 4) AS phone_suffix, consumed_at, expires_at, created_at
  FROM otp_challenges WHERE consumed_at IS NULL;
GRANT SELECT ON wallet_balances, wallet_balance_reconciliation,
  settlement_monitoring, outbox_monitoring, otp_monitoring
TO demandly_app, demandly_readonly;
GRANT EXECUTE ON FUNCTION assert_wallet_balances_reconciled() TO demandly_app, demandly_readonly;

-- Online indexes are installed by 012_concurrent_indexes.sql outside a transaction.

-- Keep high-churn tables vacuumed without imposing aggressive settings on all tables.
ALTER TABLE otp_challenges SET (
  autovacuum_vacuum_scale_factor = 0.02,
  autovacuum_analyze_scale_factor = 0.05
);
ALTER TABLE sessions SET (
  autovacuum_vacuum_scale_factor = 0.02,
  autovacuum_analyze_scale_factor = 0.05
);
ALTER TABLE operations SET (
  autovacuum_vacuum_scale_factor = 0.05,
  autovacuum_analyze_scale_factor = 0.05
);
ALTER TABLE outbox SET (
  autovacuum_vacuum_scale_factor = 0.05,
  autovacuum_analyze_scale_factor = 0.05
);

-- Idempotency state is private to the controlled function API, not directly writable by app SQL.
CREATE OR REPLACE FUNCTION begin_op(p_request uuid, p_op text, p_args jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE o operations;
BEGIN
  IF p_request IS NULL OR p_op IS NULL OR p_args IS NULL THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  INSERT INTO operations (request_id, op, args) VALUES (p_request, p_op, p_args)
  ON CONFLICT (request_id) DO NOTHING;
  IF FOUND THEN RETURN NULL; END IF;
  SELECT * INTO o FROM operations WHERE request_id = p_request FOR UPDATE;
  IF o.op <> p_op OR o.args <> p_args THEN RAISE EXCEPTION 'REQUEST_ID_REUSED'; END IF;
  RETURN o.result;
END $$;

CREATE OR REPLACE FUNCTION end_op(p_request uuid, p_result jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE operations SET result = p_result WHERE request_id = p_request;
  IF NOT FOUND THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  RETURN p_result;
END $$;

-- Reject NULL OTP hashes explicitly. In PL/pgSQL, "NULL <> value" is NULL, not TRUE;
-- the old branch could therefore consume a challenge on a NULL hash.
CREATE OR REPLACE FUNCTION create_otp(p_phone text, p_hash bytea) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_id uuid;
BEGIN
  IF p_phone IS NULL OR btrim(p_phone) = '' OR p_hash IS NULL THEN
    RAISE EXCEPTION 'BAD_REQUEST';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('otp:' || p_phone, 0));
  IF (SELECT count(*) FROM otp_challenges
       WHERE phone = p_phone AND created_at > now() - interval '1 hour') >= 5 THEN
    RAISE EXCEPTION 'OTP_RATE_LIMIT';
  END IF;
  INSERT INTO otp_challenges (phone, code_hash, expires_at)
  VALUES (p_phone, p_hash, now() + interval '5 minutes') RETURNING id INTO v_id;
  RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION verify_otp(p_phone text, p_hash bytea) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE c otp_challenges;
BEGIN
  IF p_phone IS NULL OR p_hash IS NULL THEN RETURN false; END IF;
  SELECT * INTO c FROM otp_challenges WHERE phone = p_phone
   ORDER BY created_at DESC, id LIMIT 1 FOR UPDATE;
  IF NOT FOUND OR c.consumed_at IS NOT NULL OR c.expires_at < now() OR c.attempts >= 5 THEN
    RETURN false;
  END IF;
  IF c.code_hash IS DISTINCT FROM p_hash THEN
    UPDATE otp_challenges SET attempts = attempts + 1 WHERE id = c.id;
    RETURN false;
  END IF;
  UPDATE otp_challenges SET consumed_at = now() WHERE id = c.id;
  RETURN true;
END $$;

-- Numeric intermediates prevent bigint overflow before integer-paise rounding.
CREATE OR REPLACE FUNCTION best_offer(p_unit uuid, p_retailer uuid, p_price bigint, p_at timestamptz)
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
    SELECT 'price_rule', k.id,
           floor(x.mrp_paise::numeric * k.discount_bps / 10000)::bigint, k.funder
      FROM x JOIN price_rules k ON k.product_id = x.product_id
     WHERE k.active AND (
       (k.kind = 'age_markdown' AND x.d - (x.received_at AT TIME ZONE x.timezone)::date >= k.threshold_days)
       OR (k.kind = 'expiry_markdown' AND x.expiry_date - x.d <= k.threshold_days)))
  SELECT o.source, o.offer_id, o.discount, o.funder FROM offers o, x
   WHERE o.discount > 0 AND p_price::numeric <= x.mrp_paise::numeric - o.discount
   ORDER BY o.discount DESC, o.offer_id LIMIT 1
$$;

CREATE OR REPLACE FUNCTION record_sale(
  p_qr text, p_retailer uuid, p_client_sale uuid,
  p_price bigint, p_sold_at timestamptz
) RETURNS sales
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  u units; p products; b batches; s sales;
  v_tz text; v_src text; v_offer uuid; v_funder text; v_d bigint := 0;
  v_base numeric; v_r numeric; v_f numeric; v_b numeric;
  r_amt bigint; f_amt bigint; b_amt bigint;
BEGIN
  IF p_qr IS NULL OR p_retailer IS NULL OR p_client_sale IS NULL OR p_sold_at IS NULL THEN
    RAISE EXCEPTION 'BAD_REQUEST';
  END IF;
  IF p_price IS NULL OR p_price <= 0 THEN RAISE EXCEPTION 'BAD_PRICE'; END IF;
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
  IF v_src = 'promotion' THEN
    UPDATE promotions SET spent_paise = spent_paise + v_d
     WHERE id = v_offer AND (budget_paise IS NULL OR spent_paise + v_d <= budget_paise);
    IF NOT FOUND THEN v_src := NULL; END IF;
  END IF;
  IF v_src IS NULL THEN v_d := 0; v_funder := NULL; END IF;

  v_base := p_price::numeric + v_d::numeric;
  IF v_funder = 'retailer' THEN
    v_r := floor(v_base * p.retailer_margin_bps / 10000) - v_d;
    v_f := floor(v_base * p.platform_fee_bps / 10000) + p.delivery_fee_paise;
    v_b := p_price::numeric - v_r - v_f;
  ELSIF v_funder = 'platform' THEN
    v_r := floor(v_base * p.retailer_margin_bps / 10000);
    v_b := v_base - v_r - (floor(v_base * p.platform_fee_bps / 10000) + p.delivery_fee_paise);
    v_f := p_price::numeric - v_r - v_b;
  ELSE
    v_r := floor(v_base * p.retailer_margin_bps / 10000);
    v_f := floor(p_price::numeric * p.platform_fee_bps / 10000) + p.delivery_fee_paise;
    v_b := p_price::numeric - v_r - v_f;
  END IF;
  IF v_r < 0 OR v_b < 0 OR v_r > p_price OR v_f < 0 OR v_f > p_price THEN
    RAISE EXCEPTION 'BAD_PRICE';
  END IF;
  r_amt := v_r::bigint; f_amt := v_f::bigint; b_amt := v_b::bigint;

  INSERT INTO sales (unit_id, retailer_id, client_sale_id, price_paise,
                     retailer_paise, platform_paise, brand_paise, sold_at, currency_code)
  VALUES (u.id, p_retailer, p_client_sale, p_price, r_amt, f_amt, b_amt, p_sold_at, p.currency_code)
  RETURNING * INTO s;
  IF v_d > 0 THEN
    INSERT INTO sale_discounts VALUES (s.id, v_src, v_offer, v_d, v_funder);
  END IF;
  IF p_sold_at > now() + interval '10 minutes' OR p_sold_at < u.received_at - interval '10 minutes' THEN
    INSERT INTO fraud_flags (retailer_id, unit_id, kind)
    VALUES (p_retailer, u.id, 'suspicious_sale_time');
  END IF;
  UPDATE order_items SET status = 'lost_to_counter_sale'
   WHERE unit_id = u.id AND status = 'reserved';
  UPDATE units SET status = 'sold' WHERE id = u.id;
  INSERT INTO wallet_entries (party, party_id, kind, amount_paise, sale_id, currency_code) VALUES
    ('retailer', p_retailer, 'sale_due', -(p_price - r_amt), s.id, p.currency_code),
    ('brand', p.brand_id, 'sale_revenue', b_amt, s.id, p.currency_code),
    ('platform', NULL, 'platform_fee', f_amt, s.id, p.currency_code);
  RETURN s;
END $$;

CREATE OR REPLACE FUNCTION record_bundle_sale(p_request uuid, p_retailer uuid, p_bundle uuid,
  p_qrs text[], p_sold_at timestamptz) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; v_price bigint; v_mrp numeric; v_left bigint; v_share bigint;
  v_n int; v_i int := 0; x record; s sales; v_sales uuid[] := '{}';
BEGIN
  v_res := begin_op(p_request, 'bundle_sale', jsonb_build_array(p_retailer, p_bundle, p_qrs, p_sold_at));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  IF p_qrs IS NULL OR cardinality(p_qrs) = 0 OR p_sold_at IS NULL THEN
    RAISE EXCEPTION 'BAD_REQUEST';
  END IF;
  SELECT price_paise INTO v_price FROM bundles WHERE id = p_bundle AND active;
  IF NOT FOUND THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  -- Do not pre-lock units here: record_sale acquires its sale advisory lock before
  -- the unit row. Pre-locking would invert that order and can deadlock with a counter sale.
  IF EXISTS (
    SELECT 1 FROM (SELECT b.product_id, count(*)::int AS n FROM units u
                     JOIN batches b ON b.id = u.batch_id WHERE u.qr_code = ANY(p_qrs) GROUP BY 1) g
      FULL JOIN (SELECT product_id, qty FROM bundle_items WHERE bundle_id = p_bundle) i USING (product_id)
     WHERE g.n IS DISTINCT FROM i.qty) THEN
    RAISE EXCEPTION 'BUNDLE_MISMATCH';
  END IF;
  SELECT count(*), sum(p.mrp_paise::numeric) INTO v_n, v_mrp FROM units u
    JOIN batches b ON b.id = u.batch_id JOIN products p ON p.id = b.product_id
   WHERE u.qr_code = ANY(p_qrs);
  IF v_n <> cardinality(p_qrs) OR v_price::numeric > v_mrp THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  v_left := v_price;
  FOR x IN SELECT u.qr_code, p.mrp_paise FROM units u JOIN batches b ON b.id = u.batch_id
             JOIN products p ON p.id = b.product_id WHERE u.qr_code = ANY(p_qrs) ORDER BY u.id LOOP
    v_i := v_i + 1;
    v_share := CASE WHEN v_i = v_n THEN v_left
                    ELSE floor(v_price::numeric * x.mrp_paise / v_mrp)::bigint END;
    v_left := v_left - v_share;
    s := record_sale(x.qr_code, p_retailer, md5(p_request::text || x.qr_code)::uuid, v_share, p_sold_at);
    v_sales := v_sales || s.id;
  END LOOP;
  RETURN end_op(p_request, jsonb_build_object('sale_ids', v_sales, 'total_paise', v_price));
END $$;

-- Collection allocation consumes the compact kind balances, not the complete ledger.
CREATE OR REPLACE FUNCTION allocate_collections(p_retailer uuid, p_settlement uuid) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE v_avail bigint; v_take bigint; v_currency text; x record;
BEGIN
  SELECT currency_code INTO v_currency FROM settlements WHERE id = p_settlement;
  IF v_currency IS NULL THEN RAISE EXCEPTION 'UNKNOWN_SETTLEMENT'; END IF;
  SELECT coalesce(sum(balance_paise), 0) INTO v_avail
    FROM wallet_balance_accounts
   WHERE party = 'retailer' AND party_id = p_retailer AND currency_code = v_currency
     AND kind IN ('payment','claim_payout','refund');
  v_avail := v_avail - coalesce((SELECT sum(c.amount_paise) FROM sale_collections c
      JOIN sales s ON s.id = c.sale_id
     WHERE s.retailer_id = p_retailer AND s.currency_code = v_currency
       AND NOT EXISTS (SELECT 1 FROM sale_reversals v WHERE v.sale_id = s.id)), 0);
  FOR x IN
    SELECT s.id, s.price_paise - s.retailer_paise
           - coalesce((SELECT sum(amount_paise) FROM sale_collections c WHERE c.sale_id = s.id), 0) AS due
      FROM sales s
     WHERE s.retailer_id = p_retailer AND s.currency_code = v_currency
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

CREATE OR REPLACE FUNCTION brand_payable(p_brand uuid, p_currency text) RETURNS bigint
LANGUAGE sql STABLE AS $$
  WITH bal AS (
    SELECT coalesce(balance_paise, 0) AS v FROM wallet_balances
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
  SELECT greatest(least(coalesce((SELECT v FROM bal), 0) - st.pending,
                        col.v - st.committed), 0)::bigint FROM col, st
$$;

-- Balance lookups replace ledger-wide aggregation. Row locks serialize same-party requests.
CREATE OR REPLACE FUNCTION create_settlement(p_request uuid, p_party party_type, p_party_id uuid,
  p_amount bigint, p_currency text DEFAULT 'INR') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; v_max bigint; s settlements;
BEGIN
  v_res := begin_op(p_request, 'create_settlement',
    jsonb_build_array(p_party, p_party_id, p_amount, p_currency));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  IF p_party = 'retailer' THEN
    PERFORM 1 FROM retailers WHERE id = p_party_id FOR NO KEY UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'NOT_AVAILABLE'; END IF;
    UPDATE settlements SET status = 'expired'
     WHERE party = 'retailer' AND party_id = p_party_id AND status = 'pending' AND expires_at <= now();
    SELECT greatest(-coalesce(balance_paise, 0), 0) INTO v_max FROM wallet_balances
     WHERE party = 'retailer' AND party_id = p_party_id AND currency_code = p_currency;
  ELSIF p_party = 'brand' THEN
    PERFORM 1 FROM brands WHERE id = p_party_id FOR NO KEY UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'NOT_AVAILABLE'; END IF;
    v_max := brand_payable(p_party_id, p_currency);
  ELSE
    RAISE EXCEPTION 'BAD_REQUEST';
  END IF;
  IF p_amount IS NULL OR p_amount <= 0 OR p_amount > coalesce(v_max, 0) THEN
    RAISE EXCEPTION 'BAD_AMOUNT';
  END IF;
  IF p_party = 'retailer' THEN
    SELECT * INTO s FROM settlements
     WHERE party = 'retailer' AND party_id = p_party_id AND status = 'pending';
    IF FOUND AND (s.amount_paise <> p_amount OR s.currency_code <> p_currency) THEN
      RAISE EXCEPTION 'SETTLEMENT_OPEN';
    END IF;
  END IF;
  IF s.id IS NULL THEN
    INSERT INTO settlements (party, party_id, amount_paise, currency_code, expires_at)
    VALUES (p_party, p_party_id, p_amount, p_currency,
            CASE WHEN p_party = 'retailer' THEN now() + interval '1 hour' END)
    RETURNING * INTO s;
  END IF;
  RETURN end_op(p_request, jsonb_build_object('settlement_id', s.id, 'amount_paise', s.amount_paise,
    'expires_at', s.expires_at, 'gateway_ref', s.gateway_ref));
END $$;

CREATE OR REPLACE FUNCTION confirm_settlement(p_settlement uuid, p_payment_id text, p_amount bigint,
  p_success boolean) RETURNS settlements
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE s settlements; v_prior uuid; v_first boolean; v_balance bigint; v_excess bigint; v_refund uuid;
BEGIN
  IF p_payment_id IS NULL OR btrim(p_payment_id) = '' OR p_success IS NULL THEN
    RAISE EXCEPTION 'BAD_REQUEST';
  END IF;
  SELECT * INTO s FROM settlements WHERE id = p_settlement;
  IF NOT FOUND THEN RAISE EXCEPTION 'UNKNOWN_SETTLEMENT'; END IF;
  IF s.party = 'retailer' THEN
    PERFORM 1 FROM retailers WHERE id = s.party_id FOR NO KEY UPDATE;
  ELSE
    PERFORM 1 FROM brands WHERE id = s.party_id FOR NO KEY UPDATE;
  END IF;
  SELECT * INTO s FROM settlements WHERE id = p_settlement FOR UPDATE;
  SELECT settlement_id INTO v_prior FROM settlement_payments WHERE payment_id = p_payment_id;
  IF FOUND THEN
    IF v_prior <> s.id THEN RAISE EXCEPTION 'PAYMENT_ID_REUSED'; END IF;
    RETURN s;
  END IF;
  IF NOT p_success THEN
    IF s.status = 'pending' THEN
      UPDATE settlements SET status = 'failed' WHERE id = s.id RETURNING * INTO s;
    END IF;
    RETURN s;
  END IF;
  IF p_amount IS NULL OR p_amount <= 0 THEN RAISE EXCEPTION 'BAD_AMOUNT'; END IF;
  v_first := s.status <> 'paid';
  IF s.party = 'brand' THEN
    IF NOT v_first THEN RAISE EXCEPTION 'DUPLICATE_PAYMENT'; END IF;
    IF p_amount <> s.amount_paise THEN RAISE EXCEPTION 'AMOUNT_MISMATCH'; END IF;
  END IF;
  INSERT INTO settlement_payments (payment_id, settlement_id, amount_paise)
  VALUES (p_payment_id, s.id, p_amount);
  INSERT INTO wallet_entries (party, party_id, kind, amount_paise, settlement_id, currency_code)
  VALUES (s.party, s.party_id, 'payment',
          CASE WHEN s.party = 'retailer' THEN p_amount ELSE -p_amount END,
          CASE WHEN v_first THEN s.id END, s.currency_code);
  IF v_first THEN
    UPDATE settlements SET status = 'paid', gateway_payment_id = p_payment_id, confirmed_at = now()
     WHERE id = s.id RETURNING * INTO s;
  END IF;
  IF s.party = 'retailer' THEN
    SELECT coalesce(balance_paise, 0) INTO v_balance FROM wallet_balances
     WHERE party = 'retailer' AND party_id = s.party_id AND currency_code = s.currency_code;
    v_balance := coalesce(v_balance, 0);
    v_excess := least(p_amount, greatest(v_balance, 0));
    IF v_excess > 0 THEN
      INSERT INTO refunds (payment_id, retailer_id, amount_paise, currency_code)
      VALUES (p_payment_id, s.party_id, v_excess, s.currency_code) RETURNING id INTO v_refund;
      INSERT INTO wallet_entries (party, party_id, kind, amount_paise, currency_code)
      VALUES ('retailer', s.party_id, 'refund', -v_excess, s.currency_code);
      INSERT INTO outbox (adapter, dedupe_key, payload)
      VALUES ('razorpay_refund', 'refund:' || p_payment_id, jsonb_build_object(
        'refund_id', v_refund, 'payment_id', p_payment_id,
        'amount_paise', v_excess, 'currency', s.currency_code));
    END IF;
    PERFORM allocate_collections(s.party_id, s.id);
  END IF;
  RETURN s;
END $$;

-- Order completion follows record_sale's advisory-lock -> unit -> order-item lock order.
-- A counter sale may win first; if so record_sale rejects this order and the transaction rolls back.
CREATE OR REPLACE FUNCTION complete_order_sale(p_request uuid, p_order uuid, p_otp_hash bytea,
  p_proof_upload uuid, p_sold_at timestamptz) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; o orders; x record; s sales; v_sales uuid[] := '{}';
BEGIN
  v_res := begin_op(p_request, 'order_sale', jsonb_build_array(
    p_order, encode(p_otp_hash, 'hex'), p_proof_upload, p_sold_at));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  SELECT * INTO o FROM orders WHERE id = p_order FOR UPDATE;
  IF NOT FOUND OR o.status IN ('completed','cancelled') THEN RAISE EXCEPTION 'NOT_AVAILABLE'; END IF;
  IF p_sold_at IS NULL THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  IF p_proof_upload IS NULL THEN
    IF o.otp_hash IS NULL OR p_otp_hash IS DISTINCT FROM o.otp_hash THEN
      RAISE EXCEPTION 'BAD_PROOF';
    END IF;
  ELSIF NOT EXISTS (
    SELECT 1 FROM uploads up
     WHERE up.id = p_proof_upload AND up.owner_user_id = o.customer_user_id AND up.is_private
  ) THEN
    RAISE EXCEPTION 'BAD_PROOF';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM order_items WHERE order_id = p_order) OR
     EXISTS (SELECT 1 FROM order_items WHERE order_id = p_order AND status <> 'reserved') THEN
    RAISE EXCEPTION 'ORDER_CHANGED';
  END IF;
  FOR x IN
    SELECT i.id, i.price_paise, u.qr_code
      FROM order_items i JOIN units u ON u.id = i.unit_id
     WHERE i.order_id = p_order ORDER BY u.id
  LOOP
    -- record_sale locks the unit before changing its reservation row.
    s := record_sale(x.qr_code, o.retailer_id, x.id, x.price_paise, p_sold_at);
    UPDATE order_items SET status = 'sold'
     WHERE id = x.id AND status = 'lost_to_counter_sale';
    IF NOT FOUND THEN RAISE EXCEPTION 'ORDER_CHANGED'; END IF;
    v_sales := v_sales || s.id;
  END LOOP;
  UPDATE orders SET status = 'completed', proof_upload_id = p_proof_upload WHERE id = p_order;
  RETURN end_op(p_request, jsonb_build_object('order_id', p_order, 'sale_ids', v_sales));
END $$;

-- Bounded expiry; repeated job runs are safe and never hold an unbounded lock set.
CREATE OR REPLACE FUNCTION expire_settlements() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_n int;
BEGIN
  WITH due AS (
    SELECT id FROM settlements
     WHERE party = 'retailer' AND status = 'pending' AND expires_at <= now()
     ORDER BY expires_at, id LIMIT 1000 FOR UPDATE SKIP LOCKED
  )
  UPDATE settlements s SET status = 'expired' FROM due WHERE s.id = due.id;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $$;

-- Claims must be attached to the claimant retailer's actual unit.
CREATE FUNCTION validate_claim_unit() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM units u
     WHERE u.id = NEW.unit_id AND u.retailer_id = NEW.retailer_id
       AND u.status IN ('at_retailer','damaged','expired','returned')
  ) THEN
    RAISE EXCEPTION 'NOT_IN_YOUR_STOCK';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER claims_unit_owner
BEFORE INSERT ON claims FOR EACH ROW EXECUTE FUNCTION validate_claim_unit();

-- Decisions must identify an existing admin actor; callers still must enforce their
-- own authenticated principal and must never accept actor IDs from an untrusted client.
CREATE OR REPLACE FUNCTION reject_claim(p_claim uuid, p_actor uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF p_actor IS NULL OR NOT EXISTS (SELECT 1 FROM users WHERE id = p_actor AND role = 'admin') THEN
    RAISE EXCEPTION 'NOT_ALLOWED';
  END IF;
  UPDATE claims SET status = 'rejected', decided_by = p_actor, decided_at = now()
   WHERE id = p_claim AND status = 'open';
  RETURN FOUND;
END $$;

CREATE OR REPLACE FUNCTION approve_claim(p_request uuid, p_claim uuid, p_amount bigint, p_actor uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; c claims; v_used bigint;
BEGIN
  v_res := begin_op(p_request, 'approve_claim', jsonb_build_array(p_claim, p_amount, p_actor));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  IF p_actor IS NULL OR NOT EXISTS (SELECT 1 FROM users WHERE id = p_actor AND role = 'admin') THEN
    RAISE EXCEPTION 'NOT_ALLOWED';
  END IF;
  SELECT * INTO c FROM claims WHERE id = p_claim;
  IF NOT FOUND THEN RAISE EXCEPTION 'NOT_AVAILABLE'; END IF;
  PERFORM 1 FROM retailers WHERE id = c.retailer_id FOR NO KEY UPDATE;
  SELECT * INTO c FROM claims WHERE id = p_claim FOR UPDATE;
  IF c.status <> 'open' THEN RAISE EXCEPTION 'NOT_AVAILABLE'; END IF;
  IF p_amount IS NULL OR p_amount <= 0 OR p_amount > c.amount_paise THEN RAISE EXCEPTION 'BAD_AMOUNT'; END IF;
  SELECT coalesce(sum(approved_paise), 0) INTO v_used FROM claims
   WHERE retailer_id = c.retailer_id AND status = 'approved'
     AND decided_at >= date_trunc('month', now());
  IF v_used + p_amount > setting_int('risk.monthly_cap_paise') THEN RAISE EXCEPTION 'CAP_EXCEEDED'; END IF;
  UPDATE claims SET status = 'approved', approved_paise = p_amount, decided_by = p_actor,
         decided_at = now() WHERE id = p_claim;
  INSERT INTO wallet_entries (party, party_id, kind, amount_paise) VALUES
    ('retailer', c.retailer_id, 'claim_payout', p_amount),
    ('platform', NULL, 'claim_payout', -p_amount);
  RETURN end_op(p_request, jsonb_build_object('claim_id', p_claim, 'approved_paise', p_amount));
END $$;

-- Batched cleanup for ephemeral records. Completed idempotency records are retained 30 days.
CREATE FUNCTION cleanup_demandly(p_batch_size int DEFAULT 1000) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE n_otp int := 0; n_sessions int := 0; n_outbox int := 0;
        n_ops int := 0; n_webhooks int := 0; v_limit int;
BEGIN
  v_limit := least(greatest(coalesce(p_batch_size, 1000), 1), 1000);
  WITH doomed AS (
    SELECT id FROM otp_challenges
     WHERE expires_at < now() - interval '1 day' OR created_at < now() - interval '7 days'
     ORDER BY created_at, id LIMIT v_limit FOR UPDATE SKIP LOCKED
  )
  DELETE FROM otp_challenges t USING doomed d WHERE t.id = d.id;
  GET DIAGNOSTICS n_otp = ROW_COUNT;

  WITH doomed AS (
    SELECT id FROM sessions
     WHERE (expires_at < now() OR revoked_at < now()) AND created_at < now() - interval '1 day'
     ORDER BY created_at, id LIMIT v_limit FOR UPDATE SKIP LOCKED
  )
  DELETE FROM sessions t USING doomed d WHERE t.id = d.id;
  GET DIAGNOSTICS n_sessions = ROW_COUNT;

  WITH doomed AS (
    SELECT id FROM outbox
     WHERE sent_at < now() - interval '30 days'
     ORDER BY sent_at, id LIMIT v_limit FOR UPDATE SKIP LOCKED
  )
  DELETE FROM outbox t USING doomed d WHERE t.id = d.id;
  GET DIAGNOSTICS n_outbox = ROW_COUNT;

  WITH doomed AS (
    SELECT request_id FROM operations
     WHERE result IS NOT NULL AND created_at < now() - interval '30 days'
     ORDER BY created_at, request_id LIMIT v_limit FOR UPDATE SKIP LOCKED
  )
  DELETE FROM operations t USING doomed d WHERE t.request_id = d.request_id;
  GET DIAGNOSTICS n_ops = ROW_COUNT;

  WITH doomed AS (
    SELECT provider, event_id FROM webhook_inbox
     WHERE processed_at < now() - interval '30 days'
     ORDER BY received_at, provider, event_id LIMIT v_limit FOR UPDATE SKIP LOCKED
  )
  DELETE FROM webhook_inbox t USING doomed d
   WHERE t.provider = d.provider AND t.event_id = d.event_id;
  GET DIAGNOSTICS n_webhooks = ROW_COUNT;

  RETURN jsonb_build_object('otp_challenges', n_otp, 'sessions', n_sessions,
    'outbox', n_outbox, 'operations', n_ops, 'webhook_inbox', n_webhooks);
END $$;

-- The settings table controls stock limits, financial caps and routing thresholds.
REVOKE INSERT, UPDATE, DELETE ON settings FROM demandly_app;
GRANT SELECT ON settings TO demandly_app;
REVOKE ALL ON otp_challenges, operations FROM demandly_app;
REVOKE EXECUTE ON FUNCTION begin_op(uuid, text, jsonb), end_op(uuid, jsonb) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION create_otp(text, bytea), verify_otp(text, bytea) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION create_otp(text, bytea), verify_otp(text, bytea) TO demandly_app;
REVOKE EXECUTE ON FUNCTION cleanup_demandly(int) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION cleanup_demandly(int) TO demandly_app;
REVOKE EXECUTE ON FUNCTION assert_wallet_balances_reconciled() FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION maintain_wallet_balance() FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION validate_claim_unit() FROM PUBLIC;

COMMIT;
