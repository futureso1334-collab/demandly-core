BEGIN;
ALTER TABLE order_payments DROP CONSTRAINT order_payments_status_check;
ALTER TABLE order_payments ADD CONSTRAINT order_payments_status_check
  CHECK (status IN ('initializing','creating','pending','captured','failed','refunded'));
COMMIT;