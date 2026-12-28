-- Backend role grants and a serialized checkout initialization state.
BEGIN;

ALTER TABLE order_payments DROP CONSTRAINT order_payments_status_check;
ALTER TABLE order_payments ADD CONSTRAINT order_payments_status_check
  CHECK (status IN ('initializing','creating','pending','captured','failed','refunded'));

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['customer_carts','customer_cart_items','order_payments',
                           'order_fulfillment','order_dispatches','order_fulfillment_events'] LOOP
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON %I TO demandly_api, demandly_app', t);
    EXECUTE format('CREATE POLICY demandly_app_access ON %I FOR ALL TO demandly_app USING (true) WITH CHECK (true)', t);
  END LOOP;
END $$;

GRANT USAGE ON SCHEMA public TO demandly_api, demandly_app;
GRANT EXECUTE ON FUNCTION
  place_order(uuid,uuid,uuid,text,text,jsonb,bytea),
  cancel_order(uuid,uuid),
  complete_order_sale(uuid,uuid,bytea,uuid,timestamptz),
  create_otp(text,bytea),
  verify_otp(text,bytea)
TO demandly_api, demandly_app;

COMMIT;