-- Modules 6, 7, 8, 10, 11, 13, 14, 16, 17, 18.
BEGIN;

-- 6 Stock router
CREATE TABLE router_suggestions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  unit_id uuid NOT NULL REFERENCES units(id),
  action text NOT NULL CHECK (action IN ('move','discount','bundle','return','recycle','donate')),
  target_retailer_id uuid REFERENCES retailers(id),
  net_paise bigint NOT NULL,
  options jsonb NOT NULL,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','approved','rejected','done')),
  decided_by uuid REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX router_one_open ON router_suggestions (unit_id) WHERE status = 'open';
CREATE TABLE routes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  hub_id uuid NOT NULL REFERENCES hubs(id),
  rider_user_id uuid REFERENCES riders(user_id),
  run_date date NOT NULL,
  is_night boolean NOT NULL DEFAULT true,
  est_cost_paise bigint CHECK (est_cost_paise >= 0),
  status text NOT NULL DEFAULT 'planned' CHECK (status IN ('planned','active','done'))
);
CREATE TABLE route_stops (
  route_id uuid NOT NULL REFERENCES routes(id),
  seq int NOT NULL,
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  action text NOT NULL CHECK (action IN ('deliver','pickup')),
  done_at timestamptz,
  PRIMARY KEY (route_id, seq)
);

-- Estimates are rules of thumb: move 90% of MRP, bundle 75%, discount 70%, return 50%.
CREATE FUNCTION generate_router_suggestions() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_n int;
BEGIN
  WITH stale AS (
    SELECT u.id, u.retailer_id, p.id AS product_id, p.mrp_paise, r.pincode,
           b.expiry_date - current_date AS days_left
      FROM units u JOIN batches b ON b.id = u.batch_id JOIN products p ON p.id = b.product_id
      JOIN retailers r ON r.id = u.retailer_id
     WHERE u.status = 'at_retailer'
       AND u.received_at < now() - make_interval(days => setting_int('router.stale_days')::int)),
  opts AS (
    SELECT s.id AS unit_id, o.action, o.target, o.net
      FROM stale s
      LEFT JOIN LATERAL (
        SELECT x.retailer_id FROM sales x JOIN units y ON y.id = x.unit_id
          JOIN batches z ON z.id = y.batch_id JOIN retailers q ON q.id = x.retailer_id
         WHERE z.product_id = s.product_id AND q.pincode = s.pincode AND x.retailer_id <> s.retailer_id
           AND q.status = 'approved' AND x.sold_at > now() - interval '7 days'
         GROUP BY x.retailer_id ORDER BY count(*) DESC, x.retailer_id LIMIT 1) t ON true
      CROSS JOIN LATERAL (VALUES
        ('move', t.retailer_id, s.mrp_paise * 90 / 100 - setting_int('router.cost_move_paise'),
           t.retailer_id IS NOT NULL AND coalesce(s.days_left, 999) > 7),
        ('discount', NULL::uuid, s.mrp_paise * 70 / 100, coalesce(s.days_left, 999) >= 0),
        ('bundle', NULL, s.mrp_paise * 75 / 100, coalesce(s.days_left, 999) > 7),
        ('return', NULL, s.mrp_paise * 50 / 100 - setting_int('router.cost_return_paise'),
           coalesce(s.days_left, 999) > 7),
        ('donate', NULL, -setting_int('router.cost_donate_paise'), coalesce(s.days_left, 999) >= 0),
        ('recycle', NULL, -setting_int('router.cost_recycle_paise'), coalesce(s.days_left, 999) < 0)
      ) o(action, target, net, ok)
     WHERE o.ok),
  best AS (
    SELECT DISTINCT ON (unit_id) unit_id, action, target, net,
           jsonb_agg(jsonb_build_object('action', action, 'net_paise', net))
             OVER (PARTITION BY unit_id) AS options
      FROM opts ORDER BY unit_id, net DESC, action)
  INSERT INTO router_suggestions (unit_id, action, target_retailer_id, net_paise, options)
  SELECT unit_id, action, target, net, options FROM best
  ON CONFLICT (unit_id) WHERE status = 'open' DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $$;

-- 7 Demand intelligence (rules only)
CREATE VIEW pincode_demand AS
  SELECT r.country_code, r.pincode, b.product_id, s.sold_at::date AS day, count(*) AS units_sold
    FROM sales s JOIN retailers r ON r.id = s.retailer_id
    JOIN units u ON u.id = s.unit_id JOIN batches b ON b.id = u.batch_id
   WHERE NOT EXISTS (SELECT 1 FROM sale_reversals v WHERE v.sale_id = s.id)
   GROUP BY 1, 2, 3, 4;
CREATE VIEW sell_through_7d AS
  SELECT d.retailer_id, b.product_id,
         count(*) AS received,
         count(*) FILTER (WHERE s.sold_at <= d.received_at + interval '7 days') AS sold_within_7d
    FROM (SELECT dl.unit_id, dp.retailer_id, dl.received_at FROM dispatch_lines dl
            JOIN dispatches dp ON dp.id = dl.dispatch_id WHERE dl.received_at IS NOT NULL) d
    JOIN units u ON u.id = d.unit_id JOIN batches b ON b.id = u.batch_id
    LEFT JOIN sales s ON s.unit_id = d.unit_id AND s.retailer_id = d.retailer_id
   GROUP BY 1, 2;
CREATE VIEW replenishment_suggestions AS
  WITH sold AS (
    SELECT s.retailer_id, b.product_id, count(*) AS sold_7d FROM sales s
      JOIN units u ON u.id = s.unit_id JOIN batches b ON b.id = u.batch_id
     WHERE s.sold_at > now() - interval '7 days' GROUP BY 1, 2),
  held AS (
    SELECT u.retailer_id, b.product_id, count(*) AS on_hand FROM units u
      JOIN batches b ON b.id = u.batch_id
     WHERE u.status IN ('at_retailer','in_transit') GROUP BY 1, 2)
  SELECT sold.retailer_id, sold.product_id, sold.sold_7d, coalesce(held.on_hand, 0) AS on_hand,
         greatest(sold.sold_7d - coalesce(held.on_hand, 0), 0) AS suggested_qty
    FROM sold LEFT JOIN held USING (retailer_id, product_id);
CREATE VIEW stock_alerts AS
  SELECT 'stockout' AS kind, retailer_id, product_id, suggested_qty AS units
    FROM replenishment_suggestions WHERE on_hand = 0
  UNION ALL
  SELECT 'dead_stock', u.retailer_id, b.product_id, count(*)
    FROM units u JOIN batches b ON b.id = u.batch_id
   WHERE u.status = 'at_retailer' AND u.received_at < now() - interval '30 days'
   GROUP BY u.retailer_id, b.product_id;
CREATE VIEW weekly_report AS
  SELECT date_trunc('week', day)::date AS week, country_code, pincode, product_id,
         sum(units_sold) AS units_sold
    FROM pincode_demand GROUP BY 1, 2, 3, 4;
CREATE TABLE festivals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  country_code text NOT NULL REFERENCES countries(code),
  name text NOT NULL,
  starts_on date NOT NULL, ends_on date NOT NULL,
  uplift_bps int NOT NULL DEFAULT 0 CHECK (uplift_bps >= 0),
  CHECK (ends_on >= starts_on)
);

-- 8 Risk pool (flag: risk_pool)
CREATE TABLE risk_contributions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  period date NOT NULL,
  amount_paise bigint NOT NULL CHECK (amount_paise > 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (retailer_id, period)
);
CREATE TABLE claims (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  unit_id uuid NOT NULL UNIQUE REFERENCES units(id),
  kind text NOT NULL CHECK (kind IN ('damaged','theft','expired','shrinkage','launch_protection')),
  photo_upload_id uuid NOT NULL REFERENCES uploads(id),
  amount_paise bigint NOT NULL CHECK (amount_paise > 0),
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','approved','rejected')),
  approved_paise bigint CHECK (approved_paise > 0 AND approved_paise <= amount_paise),
  decided_by uuid REFERENCES users(id),
  decided_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TRIGGER risk_flag BEFORE INSERT ON risk_contributions
  FOR EACH ROW EXECUTE FUNCTION require_feature('risk_pool');
CREATE TRIGGER claims_flag BEFORE INSERT OR UPDATE ON claims
  FOR EACH ROW EXECUTE FUNCTION require_feature('risk_pool');

CREATE FUNCTION charge_risk_contribution(p_retailer uuid, p_period date, p_amount bigint)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  INSERT INTO risk_contributions (retailer_id, period, amount_paise)
  VALUES (p_retailer, p_period, p_amount) ON CONFLICT (retailer_id, period) DO NOTHING;
  IF NOT FOUND THEN RETURN false; END IF;
  INSERT INTO wallet_entries (party, party_id, kind, amount_paise) VALUES
    ('retailer', p_retailer, 'risk_contribution', -p_amount),
    ('platform', NULL, 'risk_contribution', p_amount);
  RETURN true;
END $$;

CREATE FUNCTION approve_claim(p_request uuid, p_claim uuid, p_amount bigint, p_actor uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; c claims; v_used bigint;
BEGIN
  v_res := begin_op(p_request, 'approve_claim', jsonb_build_array(p_claim, p_amount, p_actor));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  SELECT * INTO c FROM claims WHERE id = p_claim;
  IF NOT FOUND THEN RAISE EXCEPTION 'NOT_AVAILABLE'; END IF;
  PERFORM 1 FROM retailers WHERE id = c.retailer_id FOR NO KEY UPDATE;
  SELECT * INTO c FROM claims WHERE id = p_claim FOR UPDATE;
  IF c.status <> 'open' THEN RAISE EXCEPTION 'NOT_AVAILABLE'; END IF;
  IF p_amount IS NULL OR p_amount <= 0 OR p_amount > c.amount_paise THEN RAISE EXCEPTION 'BAD_AMOUNT'; END IF;
  SELECT coalesce(sum(approved_paise), 0) INTO v_used FROM claims
   WHERE retailer_id = c.retailer_id AND status = 'approved' AND decided_at >= date_trunc('month', now());
  IF v_used + p_amount > setting_int('risk.monthly_cap_paise') THEN RAISE EXCEPTION 'CAP_EXCEEDED'; END IF;
  UPDATE claims SET status = 'approved', approved_paise = p_amount, decided_by = p_actor,
         decided_at = now() WHERE id = p_claim;
  INSERT INTO wallet_entries (party, party_id, kind, amount_paise) VALUES
    ('retailer', c.retailer_id, 'claim_payout', p_amount),
    ('platform', NULL, 'claim_payout', -p_amount);
  RETURN end_op(p_request, jsonb_build_object('claim_id', p_claim, 'approved_paise', p_amount));
END $$;

-- 10 Product passport (no personal data)
CREATE FUNCTION public_passport(p_qr text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT jsonb_build_object(
    'authentic', true, 'product', p.name, 'brand', br.name, 'batch_no', b.batch_no,
    'mfg_date', b.mfg_date, 'expiry_date', b.expiry_date, 'status', u.status,
    'warranty_days', p.warranty_days, 'disposal', p.disposal_info,
    'history', (SELECT jsonb_agg(jsonb_build_object('status', m.status, 'at', m.created_at) ORDER BY m.id)
                  FROM stock_movements m WHERE m.unit_id = u.id))
    FROM units u JOIN batches b ON b.id = u.batch_id JOIN products p ON p.id = b.product_id
    JOIN brands br ON br.id = p.brand_id
   WHERE u.qr_code = p_qr
$$;

-- 11 Discovery
CREATE VIEW public_stores AS
  SELECT id, shop_name, category, address, pincode, city, lat, lng
    FROM retailers WHERE status = 'approved';
CREATE VIEW public_products AS
  SELECT u.retailer_id, p.id AS product_id, p.name, p.brand_id, p.mrp_paise, p.currency_code,
         p.is_trial_pack, count(*) AS units_available
    FROM units u JOIN batches b ON b.id = u.batch_id JOIN products p ON p.id = b.product_id
    JOIN retailers r ON r.id = u.retailer_id
   WHERE u.status = 'at_retailer' AND r.status = 'approved' AND p.active
     AND (b.expiry_date IS NULL OR b.expiry_date > current_date)
     AND NOT EXISTS (SELECT 1 FROM order_items o WHERE o.unit_id = u.id AND o.status = 'reserved')
   GROUP BY u.retailer_id, p.id;
CREATE VIEW public_brands AS
  SELECT id, name, story, is_local, created_at FROM brands WHERE status = 'approved';
CREATE TABLE referrals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  referrer_user_id uuid NOT NULL REFERENCES users(id),
  referred_user_id uuid NOT NULL UNIQUE REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (referrer_user_id <> referred_user_id)
);
CREATE TABLE feedback (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id),
  retailer_id uuid REFERENCES retailers(id),
  product_id uuid REFERENCES products(id),
  rating int NOT NULL CHECK (rating BETWEEN 1 AND 5),
  comment text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE sample_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id),
  product_id uuid NOT NULL REFERENCES products(id),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, product_id)
);

-- 2 Trust score: weights 20/15/25/25/10/5. Missing data scores full marks for that part.
CREATE FUNCTION compute_trust_score(p_retailer uuid) RETURNS retailer_scores
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE s retailer_scores; v_acc int; v_avl int; v_con int; v_pay int; v_dmg int; v_fb int;
BEGIN
  SELECT coalesce(round(100 - 100.0 * sum(cardinality(missing_qr)) / nullif(sum(expected_units), 0)), 100)
    INTO v_acc FROM stock_audits WHERE retailer_id = p_retailer;
  SELECT CASE WHEN count(*) = 0 THEN 100
              ELSE round(100.0 * count(*) FILTER (WHERE on_hand > 0) / count(*)) END
    INTO v_avl FROM replenishment_suggestions WHERE retailer_id = p_retailer;
  SELECT coalesce(round(100.0 * sum(sold_within_7d) / nullif(sum(received), 0)), 100)
    INTO v_con FROM sell_through_7d WHERE retailer_id = p_retailer;
  v_pay := CASE WHEN EXISTS (SELECT 1 FROM overdue_retailers WHERE retailer_id = p_retailer)
                THEN 0 ELSE 100 END;
  SELECT coalesce(round(100 - 100.0 * (SELECT count(*) FROM returns r JOIN return_lines l
            ON l.return_id = r.id WHERE r.retailer_id = p_retailer AND r.reason = 'damaged')
          / nullif(count(*), 0)), 100)
    INTO v_dmg FROM dispatches d JOIN dispatch_lines dl ON dl.dispatch_id = d.id
   WHERE d.retailer_id = p_retailer;
  SELECT coalesce(round(avg(rating) * 20), 100) INTO v_fb FROM feedback WHERE retailer_id = p_retailer;
  v_acc := greatest(v_acc, 0); v_dmg := greatest(v_dmg, 0);
  INSERT INTO retailer_scores (retailer_id, scan_accuracy, availability, conversion, payment,
                               damage_returns, feedback, total)
  VALUES (p_retailer, v_acc, v_avl, v_con, v_pay, v_dmg, v_fb,
          (v_acc * 20 + v_avl * 15 + v_con * 25 + v_pay * 25 + v_dmg * 10 + v_fb * 5) / 100)
  RETURNING * INTO s;
  RETURN s;
END $$;

-- 13 Finance (flag: finance). A regulated lender decides and holds the money.
CREATE TABLE lender_partners (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL, licence_no text NOT NULL, active boolean NOT NULL DEFAULT false
);
CREATE TABLE credit_scores (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  score int NOT NULL, factors jsonb NOT NULL, consent_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE finance_offers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  lender_id uuid NOT NULL REFERENCES lender_partners(id),
  retailer_id uuid REFERENCES retailers(id), brand_id uuid REFERENCES brands(id),
  kind text NOT NULL CHECK (kind IN ('working_capital','invoice_financing')),
  amount_paise bigint NOT NULL CHECK (amount_paise > 0),
  currency_code text NOT NULL DEFAULT 'INR' REFERENCES currencies(code),
  annual_rate_bps int NOT NULL CHECK (annual_rate_bps >= 0),
  tenure_days int NOT NULL CHECK (tenure_days > 0),
  expires_at timestamptz NOT NULL,
  CHECK (num_nonnulls(retailer_id, brand_id) = 1)
);
CREATE TABLE finance_applications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  offer_id uuid NOT NULL UNIQUE REFERENCES finance_offers(id),
  status text NOT NULL DEFAULT 'submitted'
    CHECK (status IN ('submitted','approved','rejected','disbursed','closed')),
  lender_ref text UNIQUE,
  auto_repay_consent_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE finance_repayments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  application_id uuid NOT NULL REFERENCES finance_applications(id),
  amount_paise bigint NOT NULL,
  lender_ref text NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TRIGGER f1 BEFORE INSERT OR UPDATE ON credit_scores FOR EACH ROW EXECUTE FUNCTION require_feature('finance');
CREATE TRIGGER f2 BEFORE INSERT OR UPDATE ON finance_offers FOR EACH ROW EXECUTE FUNCTION require_feature('finance');
CREATE TRIGGER f3 BEFORE INSERT OR UPDATE ON finance_applications FOR EACH ROW EXECUTE FUNCTION require_feature('finance');
CREATE TRIGGER f4 BEFORE INSERT ON finance_repayments FOR EACH ROW EXECUTE FUNCTION require_feature('finance');

-- 14 Partner app
CREATE TABLE partners (
  user_id uuid PRIMARY KEY REFERENCES users(id),
  name text NOT NULL, hub_id uuid REFERENCES hubs(id),
  commission_bps int NOT NULL DEFAULT 0 CHECK (commission_bps BETWEEN 0 AND 10000),
  status approval_status NOT NULL DEFAULT 'pending'
);
CREATE TABLE partner_retailers (
  retailer_id uuid PRIMARY KEY REFERENCES retailers(id),
  partner_user_id uuid NOT NULL REFERENCES partners(user_id),
  onboarded boolean NOT NULL DEFAULT false
);
CREATE TABLE partner_visits (
  id uuid PRIMARY KEY,                       -- client generated, safe to retry offline
  partner_user_id uuid NOT NULL REFERENCES partners(user_id),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  checklist jsonb NOT NULL DEFAULT '{}',
  audit_id uuid REFERENCES stock_audits(id),
  shelf_photo_upload_id uuid REFERENCES uploads(id),
  visited_at timestamptz NOT NULL
);
CREATE TABLE partner_commissions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  partner_user_id uuid NOT NULL REFERENCES partners(user_id),
  source_type text NOT NULL, source_id uuid NOT NULL,
  amount_paise bigint NOT NULL,              -- negative = reversal
  currency_code text NOT NULL DEFAULT 'INR' REFERENCES currencies(code),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (partner_user_id, source_type, source_id)
);

-- 16 Admin control tower
CREATE TABLE audit_log (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  actor_user_id uuid REFERENCES users(id),
  action text NOT NULL, entity text NOT NULL, entity_id text NOT NULL,
  detail jsonb NOT NULL DEFAULT '{}',
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE VIEW admin_map AS
  SELECT 'hub' AS kind, h.id, h.name, h.lat, h.lng,
         (SELECT count(*) FROM units u WHERE u.hub_id = h.id AND u.status = 'at_brand') AS units
    FROM hubs h
  UNION ALL
  SELECT 'retailer', r.id, r.shop_name, r.lat, r.lng,
         (SELECT count(*) FROM units u WHERE u.retailer_id = r.id AND u.status = 'at_retailer')
    FROM retailers r WHERE r.status = 'approved';
CREATE VIEW retailer_rankings AS
  SELECT DISTINCT ON (retailer_id) retailer_id, total, computed_at
    FROM retailer_scores ORDER BY retailer_id, computed_at DESC;

-- 17 Integrations
CREATE TABLE invoice_sequences (
  seller_ref text NOT NULL, fiscal_year text NOT NULL, last_no int NOT NULL DEFAULT 0,
  PRIMARY KEY (seller_ref, fiscal_year)
);
CREATE TABLE invoices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_ref text NOT NULL, fiscal_year text NOT NULL, invoice_no int NOT NULL,
  buyer_party party_type NOT NULL, buyer_id uuid,
  source_type text NOT NULL, source_id uuid NOT NULL,
  lines jsonb NOT NULL,
  taxable_paise bigint NOT NULL, tax_paise bigint NOT NULL CHECK (tax_paise >= 0),
  total_paise bigint NOT NULL,
  currency_code text NOT NULL DEFAULT 'INR' REFERENCES currencies(code),
  irn text UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (seller_ref, fiscal_year, invoice_no),
  UNIQUE (source_type, source_id),
  CHECK (total_paise = taxable_paise + tax_paise)
);
CREATE TRIGGER einvoice_flag BEFORE INSERT OR UPDATE ON invoices FOR EACH ROW
  WHEN (NEW.irn IS NOT NULL) EXECUTE FUNCTION require_feature('einvoicing');
CREATE FUNCTION next_invoice_no(p_seller text, p_fy text) RETURNS int
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
  INSERT INTO invoice_sequences AS s VALUES (p_seller, p_fy, 1)
  ON CONFLICT (seller_ref, fiscal_year) DO UPDATE SET last_no = s.last_no + 1
  RETURNING last_no
$$;
CREATE TABLE api_keys (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  brand_id uuid NOT NULL REFERENCES brands(id),
  key_prefix text NOT NULL, key_hash bytea NOT NULL UNIQUE,
  scopes text[] NOT NULL DEFAULT '{}',
  revoked_at timestamptz, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE webhook_endpoints (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  brand_id uuid NOT NULL REFERENCES brands(id),
  url text NOT NULL CHECK (url LIKE 'https://%'),
  secret_ref text NOT NULL, events text[] NOT NULL, active boolean NOT NULL DEFAULT true
);
CREATE TABLE webhook_inbox (
  provider text NOT NULL, event_id text NOT NULL,
  payload jsonb NOT NULL, processed_at timestamptz,
  received_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (provider, event_id)
);
CREATE TABLE outbox (                          -- UPI, WhatsApp, ERP, webhooks via adapters
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  adapter text NOT NULL, dedupe_key text NOT NULL UNIQUE,
  payload jsonb NOT NULL, attempts int NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT now(), sent_at timestamptz
);
CREATE INDEX ON outbox (next_attempt_at) WHERE sent_at IS NULL;
CREATE TABLE export_jobs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  requested_by uuid NOT NULL REFERENCES users(id),
  kind text NOT NULL CHECK (kind IN ('tally','zoho','labels','report','erp')),
  params jsonb NOT NULL DEFAULT '{}',
  status text NOT NULL DEFAULT 'queued' CHECK (status IN ('queued','done','failed')),
  upload_id uuid REFERENCES uploads(id),
  created_at timestamptz NOT NULL DEFAULT now()
);

-- 18 Analytics
CREATE VIEW brand_report AS
  SELECT p.brand_id, s.sold_at::date AS day, s.currency_code, count(*) AS units_sold,
         sum(s.price_paise)::bigint AS gross_paise, sum(s.brand_paise)::bigint AS brand_paise
    FROM sales s JOIN units u ON u.id = s.unit_id JOIN batches b ON b.id = u.batch_id
    JOIN products p ON p.id = b.product_id
   WHERE NOT EXISTS (SELECT 1 FROM sale_reversals v WHERE v.sale_id = s.id)
   GROUP BY 1, 2, 3;
CREATE VIEW retailer_report AS
  SELECT s.retailer_id, s.sold_at::date AS day, s.currency_code, count(*) AS units_sold,
         sum(s.price_paise)::bigint AS gross_paise, sum(s.retailer_paise)::bigint AS margin_paise
    FROM sales s WHERE NOT EXISTS (SELECT 1 FROM sale_reversals v WHERE v.sale_id = s.id)
   GROUP BY 1, 2, 3;
CREATE VIEW platform_report AS
  SELECT s.sold_at::date AS day, s.currency_code, count(*) AS units_sold,
         sum(s.price_paise)::bigint AS gross_paise, sum(s.platform_paise)::bigint AS platform_paise
    FROM sales s WHERE NOT EXISTS (SELECT 1 FROM sale_reversals v WHERE v.sale_id = s.id)
   GROUP BY 1, 2;
CREATE VIEW cohort_report AS
  SELECT date_trunc('month', r.created_at)::date AS cohort,
         date_trunc('month', s.sold_at)::date AS month,
         count(DISTINCT s.retailer_id) AS active_retailers, count(*) AS units_sold
    FROM sales s JOIN retailers r ON r.id = s.retailer_id GROUP BY 1, 2;
-- Pilot targets: repeat 60%+, sell-through 40%+, reallocation 50%+, damaged/missing <3%, brands 70%+
CREATE VIEW pilot_metrics AS
  SELECT
    (SELECT 100.0 * count(*) FILTER (WHERE n > 1) / nullif(count(*), 0) FROM
       (SELECT retailer_id, count(*) AS n FROM dispatches GROUP BY 1) x) AS repeat_participation_pct,
    (SELECT 100.0 * sum(sold_within_7d) / nullif(sum(received), 0) FROM sell_through_7d) AS sell_through_7d_pct,
    (SELECT 100.0 * count(*) FILTER (WHERE EXISTS (SELECT 1 FROM sales s WHERE s.unit_id = r.unit_id))
              / nullif(count(*), 0)
       FROM router_suggestions r WHERE status = 'done') AS reallocation_success_pct,
    (SELECT 100.0 * count(*) FILTER (WHERE status IN ('damaged','lost')) / nullif(count(*), 0)
       FROM units WHERE status <> 'at_brand') AS damaged_missing_pct,
    (SELECT 100.0 * count(*) FILTER (WHERE EXISTS (
              SELECT 1 FROM batches b JOIN products p ON p.id = b.product_id
               WHERE p.brand_id = br.id AND b.mfg_date > current_date - 90))
              / nullif(count(*), 0) FROM brands br WHERE status = 'approved') AS brands_continuing_pct;

COMMIT;
