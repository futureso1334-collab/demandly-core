-- 013: durable fraud scan attempts and settlement overpayment protection.
-- Additive only: preserve all previously released migration files.

CREATE TABLE IF NOT EXISTS scan_attempts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  retailer_id uuid NOT NULL REFERENCES retailers(id) ON DELETE CASCADE,
  attempted_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS scan_attempts_retailer_time
  ON scan_attempts (retailer_id, attempted_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS scan_attempts_retention
  ON scan_attempts (attempted_at, id);

CREATE OR REPLACE FUNCTION record_scan_failure(p_retailer uuid, p_window interval DEFAULT interval '10 minutes')
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_count integer;
BEGIN
  IF p_retailer IS NULL OR p_window IS NULL OR p_window <= interval '0' THEN
    RAISE EXCEPTION 'BAD_REQUEST';
  END IF;
  INSERT INTO scan_attempts (retailer_id) VALUES (p_retailer);
  DELETE FROM scan_attempts
   WHERE retailer_id = p_retailer AND attempted_at < now() - p_window;
  SELECT count(*)::integer INTO v_count FROM scan_attempts
   WHERE retailer_id = p_retailer AND attempted_at >= now() - p_window;
  RETURN v_count;
END $$;

REVOKE ALL ON scan_attempts FROM PUBLIC, demandly_app;
GRANT EXECUTE ON FUNCTION record_scan_failure(uuid, interval) TO demandly_app;

-- Reserve the currently owed amount against recent pending payments. An existing
-- pending settlement is returned only for an exact retry; a different amount is refused.
CREATE OR REPLACE FUNCTION create_settlement(p_request uuid, p_party party_type, p_party_id uuid,
  p_amount bigint, p_currency text DEFAULT 'INR') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_res jsonb; v_max bigint; v_pending bigint := 0; s settlements;
BEGIN
  v_res := begin_op(p_request, 'create_settlement',
    jsonb_build_array(p_party, p_party_id, p_amount, p_currency));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;

  IF p_party = 'retailer' THEN
    PERFORM 1 FROM retailers WHERE id = p_party_id FOR NO KEY UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'NOT_AVAILABLE'; END IF;
    UPDATE settlements SET status = 'expired'
     WHERE party = 'retailer' AND party_id = p_party_id AND status = 'pending' AND expires_at <= now();

    SELECT * INTO s FROM settlements
     WHERE party = 'retailer' AND party_id = p_party_id AND status = 'pending'
       AND currency_code = p_currency
     ORDER BY created_at DESC, id DESC LIMIT 1 FOR UPDATE;
    IF FOUND THEN
      IF s.amount_paise <> p_amount THEN RAISE EXCEPTION 'SETTLEMENT_OPEN'; END IF;
      RETURN end_op(p_request, jsonb_build_object('settlement_id', s.id, 'amount_paise', s.amount_paise,
        'expires_at', s.expires_at, 'gateway_ref', s.gateway_ref));
    END IF;

    SELECT greatest(-coalesce(balance_paise, 0), 0) INTO v_max FROM wallet_balances
     WHERE party = 'retailer' AND party_id = p_party_id AND currency_code = p_currency;
    SELECT coalesce(sum(amount_paise), 0)::bigint INTO v_pending
      FROM settlements
     WHERE party = 'retailer' AND party_id = p_party_id AND currency_code = p_currency
       AND status = 'pending' AND created_at >= now() - interval '1 hour';
    v_max := greatest(coalesce(v_max, 0) - v_pending, 0);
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

  INSERT INTO settlements (party, party_id, amount_paise, currency_code, expires_at)
  VALUES (p_party, p_party_id, p_amount, p_currency,
          CASE WHEN p_party = 'retailer' THEN now() + interval '1 hour' END)
  RETURNING * INTO s;

  RETURN end_op(p_request, jsonb_build_object('settlement_id', s.id, 'amount_paise', s.amount_paise,
    'expires_at', s.expires_at, 'gateway_ref', s.gateway_ref));
END $$;

-- A late/second payment cannot overpay debt after another payment or collection
-- has already reduced it. Raising DUPLICATE_PAYMENT lets the verified webhook path
-- queue a provider refund without crediting the ledger.
CREATE OR REPLACE FUNCTION confirm_settlement(p_settlement uuid, p_payment_id text, p_amount bigint,
  p_success boolean) RETURNS settlements
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  s settlements; v_prior uuid; v_first boolean; v_balance bigint;
  v_excess bigint; v_refund uuid; v_due bigint;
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
  ELSE
    IF NOT v_first THEN RAISE EXCEPTION 'DUPLICATE_PAYMENT'; END IF;
    SELECT coalesce(balance_paise, 0) INTO v_balance FROM wallet_balances
     WHERE party = 'retailer' AND party_id = s.party_id AND currency_code = s.currency_code;
    v_due := greatest(-coalesce(v_balance, 0), 0);
    IF p_amount > v_due THEN RAISE EXCEPTION 'DUPLICATE_PAYMENT'; END IF;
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
    PERFORM allocate_collections(s.party_id, s.id);
  END IF;
  RETURN s;
END $$;
