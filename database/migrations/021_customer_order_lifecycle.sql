-- Customer checkout, payment attempts, fulfilment and last-mile dispatch.
BEGIN;

CREATE TABLE customer_carts (
  customer_user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE customer_cart_items (
  customer_user_id uuid NOT NULL REFERENCES customer_carts(customer_user_id) ON DELETE CASCADE,
  product_id uuid NOT NULL REFERENCES products(id),
  quantity integer NOT NULL CHECK (quantity BETWEEN 1 AND 50),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (customer_user_id, product_id)
);

CREATE TABLE order_payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL REFERENCES orders(id),
  request_id uuid NOT NULL UNIQUE,
  provider text NOT NULL CHECK (provider = 'razorpay'),
  provider_order_id text NOT NULL UNIQUE,
  provider_payment_id text UNIQUE,
  amount_paise bigint NOT NULL CHECK (amount_paise > 0),
  currency_code text NOT NULL REFERENCES currencies(code),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('initializing','creating','pending','captured','failed','refunded')),
  failure_code text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  captured_at timestamptz
);
CREATE INDEX order_payments_order_created_idx ON order_payments(order_id, created_at DESC);

CREATE TABLE order_fulfillment (
  order_id uuid PRIMARY KEY REFERENCES orders(id),
  retailer_user_id uuid NOT NULL REFERENCES users(id),
  status text NOT NULL DEFAULT 'awaiting_payment'
    CHECK (status IN ('awaiting_payment','accepted','preparing','ready','dispatched','delivered','cancelled')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX order_fulfillment_retailer_status_idx ON order_fulfillment(retailer_user_id, status, updated_at DESC);

CREATE TABLE order_dispatches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL UNIQUE REFERENCES orders(id),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  created_by uuid NOT NULL REFERENCES users(id),
  rider_user_id uuid REFERENCES riders(user_id),
  status text NOT NULL DEFAULT 'created'
    CHECK (status IN ('created','assigned','picked_up','delivered','cancelled')),
  created_at timestamptz NOT NULL DEFAULT now(),
  assigned_at timestamptz,
  picked_up_at timestamptz,
  delivered_at timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX order_dispatches_rider_status_idx ON order_dispatches(rider_user_id, status, updated_at DESC);

CREATE TABLE order_fulfillment_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL REFERENCES orders(id),
  actor_user_id uuid NOT NULL REFERENCES users(id),
  from_status text,
  to_status text NOT NULL,
  note text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX order_fulfillment_events_order_created_idx ON order_fulfillment_events(order_id, created_at);

-- Partner commission is recorded atomically with the sale ledger, not by a later best-effort worker.
CREATE OR REPLACE FUNCTION accrue_partner_commission_for_sale()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  INSERT INTO partner_commissions(partner_user_id, source_type, source_id, amount_paise, currency_code)
  SELECT pr.partner_user_id, 'sale', NEW.id,
         floor(NEW.price_paise::numeric * p.commission_bps / 10000)::bigint,
         NEW.currency_code
    FROM partner_retailers pr
    JOIN partners p ON p.user_id = pr.partner_user_id
   WHERE pr.retailer_id = NEW.retailer_id
     AND pr.onboarded = true
     AND p.status = 'approved'
     AND p.commission_bps > 0
  ON CONFLICT (partner_user_id, source_type, source_id) DO NOTHING;
  RETURN NEW;
END;
$$;

CREATE TRIGGER sales_partner_commission
AFTER INSERT ON sales
FOR EACH ROW EXECUTE FUNCTION accrue_partner_commission_for_sale();

-- Keep the existing order summary in sync with dispatch assignment and rider progress.
CREATE OR REPLACE FUNCTION sync_order_dispatch_state()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF TG_OP = 'INSERT' OR NEW.rider_user_id IS DISTINCT FROM OLD.rider_user_id THEN
    UPDATE orders SET rider_user_id = NEW.rider_user_id,
      status = CASE WHEN NEW.rider_user_id IS NULL THEN status ELSE 'assigned' END
     WHERE id = NEW.order_id;
  END IF;
  IF NEW.status = 'picked_up' AND (TG_OP = 'INSERT' OR OLD.status IS DISTINCT FROM NEW.status) THEN
    UPDATE orders SET status = 'out_for_delivery' WHERE id = NEW.order_id AND status = 'assigned';
  END IF;
  IF NEW.status = 'delivered' AND (TG_OP = 'INSERT' OR OLD.status IS DISTINCT FROM NEW.status) THEN
    UPDATE orders SET status = 'completed' WHERE id = NEW.order_id AND status <> 'completed';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER order_dispatch_state_sync
AFTER INSERT OR UPDATE OF rider_user_id, status ON order_dispatches
FOR EACH ROW EXECUTE FUNCTION sync_order_dispatch_state();

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['customer_carts','customer_cart_items','order_payments',
                           'order_fulfillment','order_dispatches','order_fulfillment_events'] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON %I FROM PUBLIC, anon, authenticated', t);
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON %I TO demandly_api, demandly_app', t);
    EXECUTE format('CREATE POLICY demandly_api_access ON %I FOR ALL TO demandly_api USING (true) WITH CHECK (true)', t);
    EXECUTE format('CREATE POLICY demandly_app_access ON %I FOR ALL TO demandly_app USING (true) WITH CHECK (true)', t);
  END LOOP;
END $$;

REVOKE EXECUTE ON FUNCTION accrue_partner_commission_for_sale() FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION sync_order_dispatch_state() FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO demandly_api, demandly_app;
GRANT EXECUTE ON FUNCTION place_order(uuid,uuid,uuid,text,text,jsonb,bytea),
  cancel_order(uuid,uuid), complete_order_sale(uuid,uuid,bytea,uuid,timestamptz),
  create_otp(text,bytea), verify_otp(text,bytea)
TO demandly_api, demandly_app;

COMMIT;
