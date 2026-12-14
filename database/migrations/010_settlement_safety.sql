-- One open settlement per retailer, 1 hour expiry, every payment recorded, excess refunded.
BEGIN;

ALTER TABLE settlements ADD COLUMN expires_at timestamptz;   -- retailer collections only
UPDATE settlements SET expires_at = created_at + interval '1 hour' WHERE party = 'retailer';
UPDATE settlements SET status = 'expired'
 WHERE party = 'retailer' AND status = 'pending' AND expires_at <= now();
UPDATE settlements s SET status = 'expired'          -- keep only the newest still-open one
 WHERE s.party = 'retailer' AND s.status = 'pending' AND EXISTS (
   SELECT 1 FROM settlements n WHERE n.party = 'retailer' AND n.party_id = s.party_id
      AND n.status = 'pending' AND (n.created_at, n.id) > (s.created_at, s.id));
CREATE UNIQUE INDEX settlements_one_open_retailer ON settlements (party_id)
  WHERE party = 'retailer' AND status = 'pending';

CREATE TABLE settlement_payments (
  payment_id text PRIMARY KEY,
  settlement_id uuid NOT NULL REFERENCES settlements(id),
  amount_paise bigint NOT NULL CHECK (amount_paise > 0),
  received_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON settlement_payments (settlement_id);
INSERT INTO settlement_payments (payment_id, settlement_id, amount_paise, received_at)
SELECT gateway_payment_id, id, amount_paise, coalesce(confirmed_at, created_at)
  FROM settlements WHERE status = 'paid' AND gateway_payment_id IS NOT NULL;

CREATE TABLE refunds (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  payment_id text NOT NULL UNIQUE REFERENCES settlement_payments(payment_id),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  amount_paise bigint NOT NULL CHECK (amount_paise > 0),
  currency_code text NOT NULL REFERENCES currencies(code),
  status text NOT NULL DEFAULT 'queued' CHECK (status IN ('queued','done','failed')),
  gateway_refund_id text UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON refunds (retailer_id);
CREATE INDEX ON refunds (currency_code);

CREATE TRIGGER settlement_payments_lock BEFORE UPDATE OR DELETE ON settlement_payments
  FOR EACH ROW EXECUTE FUNCTION block_change();
CREATE TRIGGER settlement_payments_no_truncate BEFORE TRUNCATE ON settlement_payments
  FOR EACH STATEMENT EXECUTE FUNCTION block_change();

-- Two payments on one settlement may both cover the same sale.
ALTER TABLE sale_collections DROP CONSTRAINT sale_collections_pkey;
ALTER TABLE sale_collections ADD COLUMN id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY;
CREATE INDEX ON sale_collections (settlement_id, sale_id);

-- As before, but refunded money no longer counts as collected.
CREATE OR REPLACE FUNCTION allocate_collections(p_retailer uuid, p_settlement uuid) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE v_avail bigint; v_take bigint; x record;
BEGIN
  SELECT coalesce(sum(amount_paise), 0) INTO v_avail FROM wallet_entries
   WHERE party = 'retailer' AND party_id = p_retailer
     AND kind IN ('payment','claim_payout','refund');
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

CREATE FUNCTION expire_settlements() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_n int;
BEGIN
  UPDATE settlements SET status = 'expired'
   WHERE party = 'retailer' AND status = 'pending' AND expires_at <= now();
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $$;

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
    UPDATE settlements SET status = 'expired'
     WHERE party = 'retailer' AND party_id = p_party_id AND status = 'pending' AND expires_at <= now();
    SELECT greatest(-coalesce(sum(amount_paise), 0), 0) INTO v_max FROM wallet_entries
     WHERE party = 'retailer' AND party_id = p_party_id AND currency_code = p_currency;
  ELSIF p_party = 'brand' THEN
    PERFORM 1 FROM brands WHERE id = p_party_id FOR NO KEY UPDATE;
    v_max := brand_payable(p_party_id, p_currency);
  ELSE
    RAISE EXCEPTION 'BAD_REQUEST';
  END IF;
  IF p_amount IS NULL OR p_amount <= 0 OR p_amount > v_max THEN RAISE EXCEPTION 'BAD_AMOUNT'; END IF;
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

-- p_amount is what the gateway says it captured. Retailer money is always recorded.
CREATE OR REPLACE FUNCTION confirm_settlement(p_settlement uuid, p_payment_id text, p_amount bigint,
  p_success boolean) RETURNS settlements
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE s settlements; v_prior uuid; v_first boolean; v_balance bigint; v_excess bigint; v_refund uuid;
BEGIN
  IF p_payment_id IS NULL OR p_success IS NULL THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  SELECT * INTO s FROM settlements WHERE id = p_settlement;
  IF NOT FOUND THEN RAISE EXCEPTION 'UNKNOWN_SETTLEMENT'; END IF;
  IF s.party = 'retailer' THEN
    PERFORM 1 FROM retailers WHERE id = s.party_id FOR NO KEY UPDATE;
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

  IF s.party = 'brand' THEN      -- outgoing payout: strict, and never recorded twice
    IF NOT v_first THEN RAISE EXCEPTION 'DUPLICATE_PAYMENT'; END IF;
    IF p_amount <> s.amount_paise THEN RAISE EXCEPTION 'AMOUNT_MISMATCH'; END IF;
  END IF;

  INSERT INTO settlement_payments (payment_id, settlement_id, amount_paise)
  VALUES (p_payment_id, s.id, p_amount);
  INSERT INTO wallet_entries (party, party_id, kind, amount_paise, settlement_id, currency_code)
  VALUES (s.party, s.party_id, 'payment',
          CASE WHEN s.party = 'retailer' THEN p_amount ELSE -p_amount END,
          CASE WHEN v_first THEN s.id END,   -- the column is unique: first payment only
          s.currency_code);
  IF v_first THEN
    UPDATE settlements SET status = 'paid', gateway_payment_id = p_payment_id, confirmed_at = now()
     WHERE id = s.id RETURNING * INTO s;
  END IF;

  IF s.party = 'retailer' THEN
    SELECT coalesce(sum(amount_paise), 0) INTO v_balance FROM wallet_entries
     WHERE party = 'retailer' AND party_id = s.party_id AND currency_code = s.currency_code;
    v_excess := least(p_amount, v_balance);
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

-- Gateway outcome of a queued refund. A failed refund goes back to the shop as credit.
CREATE FUNCTION complete_refund(p_refund uuid, p_gateway_refund_id text, p_success boolean)
RETURNS refunds LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE f refunds; v_settlement uuid; v_status text;
BEGIN
  IF p_success IS NULL THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  SELECT * INTO f FROM refunds WHERE id = p_refund;
  IF NOT FOUND THEN RAISE EXCEPTION 'NOT_AVAILABLE'; END IF;
  PERFORM 1 FROM retailers WHERE id = f.retailer_id FOR NO KEY UPDATE;
  SELECT * INTO f FROM refunds WHERE id = p_refund FOR UPDATE;
  v_status := CASE WHEN p_success THEN 'done' ELSE 'failed' END;
  IF f.status = v_status THEN RETURN f; END IF;
  IF f.status <> 'queued' THEN RAISE EXCEPTION 'NOT_AVAILABLE'; END IF;
  UPDATE refunds SET status = v_status, gateway_refund_id = p_gateway_refund_id
   WHERE id = f.id RETURNING * INTO f;
  IF NOT p_success THEN
    INSERT INTO wallet_entries (party, party_id, kind, amount_paise, currency_code)
    VALUES ('retailer', f.retailer_id, 'refund', f.amount_paise, f.currency_code);
    SELECT settlement_id INTO v_settlement FROM settlement_payments WHERE payment_id = f.payment_id;
    PERFORM allocate_collections(f.retailer_id, v_settlement);
  END IF;
  RETURN f;
END $$;

GRANT SELECT ON settlement_payments, refunds TO demandly_app;
REVOKE EXECUTE ON FUNCTION expire_settlements(), complete_refund(uuid, text, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION expire_settlements(), complete_refund(uuid, text, boolean) TO demandly_app;

COMMIT;
