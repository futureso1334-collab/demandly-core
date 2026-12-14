-- Modules 1, 2, 3, 5, 9, 12, 15: tables.
BEGIN;

-- 1 Brand and catalog
ALTER TABLE brands ADD COLUMN country_code text NOT NULL DEFAULT 'IN' REFERENCES countries(code),
  ADD COLUMN story text, ADD COLUMN is_local boolean NOT NULL DEFAULT false,
  ADD COLUMN created_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE products ADD COLUMN currency_code text NOT NULL DEFAULT 'INR' REFERENCES currencies(code),
  ADD COLUMN tax_code text, ADD COLUMN shelf_life_days int CHECK (shelf_life_days > 0),
  ADD COLUMN min_remaining_days int NOT NULL DEFAULT 0 CHECK (min_remaining_days >= 0),
  ADD COLUMN moq int NOT NULL DEFAULT 1 CHECK (moq > 0),
  ADD COLUMN is_trial_pack boolean NOT NULL DEFAULT false,
  ADD COLUMN warranty_days int CHECK (warranty_days >= 0), ADD COLUMN disposal_info text,
  ADD COLUMN active boolean NOT NULL DEFAULT true;
CREATE TABLE brand_documents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  brand_id uuid NOT NULL REFERENCES brands(id),
  doc_type text NOT NULL,
  upload_id uuid NOT NULL REFERENCES uploads(id),
  status approval_status NOT NULL DEFAULT 'pending',
  valid_until date,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE product_images (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id uuid NOT NULL REFERENCES products(id),
  upload_id uuid NOT NULL REFERENCES uploads(id),
  position int NOT NULL DEFAULT 0,
  UNIQUE (product_id, position)
);

-- 5 Hubs and unit location
CREATE TABLE hubs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  country_code text NOT NULL DEFAULT 'IN' REFERENCES countries(code),
  city text NOT NULL, pincode text NOT NULL,
  lat double precision, lng double precision,
  active boolean NOT NULL DEFAULT true
);
ALTER TABLE retailers ADD COLUMN city text, ADD COLUMN hub_id uuid REFERENCES hubs(id),
  ADD COLUMN country_code text NOT NULL DEFAULT 'IN' REFERENCES countries(code),
  ADD COLUMN created_at timestamptz NOT NULL DEFAULT now();
CREATE INDEX ON retailers (pincode, status);

-- 2 Retailer trust
CREATE TABLE retailer_kyc (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  doc_type text NOT NULL CHECK (doc_type IN ('aadhaar','pan','gstin','shop_license','bank')),
  last4 text CHECK (last4 ~ '^[0-9A-Z]{4}$'),
  vault_token text CHECK (NOT contains_aadhaar(vault_token)),   -- token from KYC provider
  upload_id uuid REFERENCES uploads(id),                        -- masked copy only
  status approval_status NOT NULL DEFAULT 'pending',
  consent_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE retailer_capacity (
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  brand_id uuid NOT NULL REFERENCES brands(id),
  max_units int NOT NULL CHECK (max_units >= 0),
  PRIMARY KEY (retailer_id, brand_id)
);
CREATE TABLE retailer_limits (        -- risk-based total limit
  retailer_id uuid PRIMARY KEY REFERENCES retailers(id),
  max_units int NOT NULL CHECK (max_units >= 0),
  reason text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE retailer_scores (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  scan_accuracy int NOT NULL, availability int NOT NULL, conversion int NOT NULL,
  payment int NOT NULL, damage_returns int NOT NULL, feedback int NOT NULL,
  total int NOT NULL CHECK (total BETWEEN 0 AND 100),
  computed_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON retailer_scores (retailer_id, computed_at DESC);

-- 12 Orders (reservations are used by stock operations)
CREATE TABLE riders (
  user_id uuid PRIMARY KEY REFERENCES users(id),
  hub_id uuid REFERENCES hubs(id),
  active boolean NOT NULL DEFAULT true
);
CREATE TABLE orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_user_id uuid NOT NULL REFERENCES users(id),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  fulfilment text NOT NULL CHECK (fulfilment IN ('pickup','delivery')),
  status text NOT NULL DEFAULT 'placed'
    CHECK (status IN ('placed','assigned','out_for_delivery','completed','cancelled')),
  rider_user_id uuid REFERENCES riders(user_id),
  delivery_address text,
  otp_hash bytea,
  proof_upload_id uuid REFERENCES uploads(id),
  total_paise bigint NOT NULL DEFAULT 0 CHECK (total_paise >= 0),
  currency_code text NOT NULL DEFAULT 'INR' REFERENCES currencies(code),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON orders (retailer_id, status);
CREATE INDEX ON orders (rider_user_id, status);
CREATE INDEX ON orders (customer_user_id, created_at DESC);
CREATE TABLE order_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL REFERENCES orders(id),
  unit_id uuid NOT NULL REFERENCES units(id),
  price_paise bigint NOT NULL CHECK (price_paise > 0),
  status text NOT NULL DEFAULT 'reserved'
    CHECK (status IN ('reserved','sold','released','lost_to_counter_sale'))
);
CREATE UNIQUE INDEX order_items_one_reservation ON order_items (unit_id) WHERE status = 'reserved';

-- 9 Pricing
CREATE TABLE price_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id uuid NOT NULL REFERENCES products(id),
  kind text NOT NULL CHECK (kind IN ('age_markdown','expiry_markdown')),
  threshold_days int NOT NULL CHECK (threshold_days >= 0),
  discount_bps int NOT NULL CHECK (discount_bps BETWEEN 1 AND 9000),
  funder text NOT NULL CHECK (funder IN ('brand','retailer','platform')),
  active boolean NOT NULL DEFAULT true
);
CREATE TABLE promotions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  brand_id uuid NOT NULL REFERENCES brands(id),
  product_id uuid NOT NULL REFERENCES products(id),
  retailer_id uuid REFERENCES retailers(id),
  pincode text,
  name text NOT NULL,
  discount_paise bigint NOT NULL CHECK (discount_paise > 0),
  funder text NOT NULL DEFAULT 'brand' CHECK (funder IN ('brand','retailer','platform')),
  starts_at timestamptz NOT NULL, ends_at timestamptz NOT NULL,
  budget_paise bigint CHECK (budget_paise >= 0),
  spent_paise bigint NOT NULL DEFAULT 0 CHECK (spent_paise >= 0),
  active boolean NOT NULL DEFAULT true,
  CHECK (ends_at > starts_at),
  CHECK (budget_paise IS NULL OR spent_paise <= budget_paise)
);
CREATE INDEX ON promotions (product_id, starts_at, ends_at) WHERE active;
CREATE TABLE bundles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  price_paise bigint NOT NULL CHECK (price_paise > 0),
  active boolean NOT NULL DEFAULT true
);
CREATE TABLE bundle_items (
  bundle_id uuid NOT NULL REFERENCES bundles(id),
  product_id uuid NOT NULL REFERENCES products(id),
  qty int NOT NULL CHECK (qty > 0),
  PRIMARY KEY (bundle_id, product_id)
);

-- 3, 5, 15 Movement documents
CREATE TABLE dispatches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  created_by uuid REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE dispatch_lines (
  dispatch_id uuid NOT NULL REFERENCES dispatches(id),
  unit_id uuid NOT NULL REFERENCES units(id),
  received_at timestamptz,
  PRIMARY KEY (dispatch_id, unit_id)
);
CREATE TABLE transfers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  from_hub_id uuid REFERENCES hubs(id), from_retailer_id uuid REFERENCES retailers(id),
  to_hub_id uuid REFERENCES hubs(id),   to_retailer_id uuid REFERENCES retailers(id),
  status text NOT NULL DEFAULT 'in_transit' CHECK (status IN ('in_transit','received')),
  created_by uuid REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (num_nonnulls(from_hub_id, from_retailer_id) <= 1),   -- none = from brand
  CHECK (num_nonnulls(to_hub_id, to_retailer_id) = 1)
);
CREATE TABLE transfer_lines (
  transfer_id uuid NOT NULL REFERENCES transfers(id),
  unit_id uuid NOT NULL REFERENCES units(id),
  PRIMARY KEY (transfer_id, unit_id)
);
ALTER TABLE units ADD COLUMN hub_id uuid REFERENCES hubs(id),
  ADD COLUMN transfer_id uuid REFERENCES transfers(id),
  ADD CONSTRAINT units_hub_location CHECK (hub_id IS NULL OR status NOT IN ('in_transit','at_retailer','sold'));
CREATE INDEX ON units (hub_id, status);
CREATE INDEX ON units (batch_id, status);

CREATE TABLE returns (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  reason text NOT NULL CHECK (reason IN ('damaged','expired','wrong_product','low_demand')),
  destination text NOT NULL CHECK (destination IN ('hub','brand','recycler')),
  hub_id uuid REFERENCES hubs(id),
  status text NOT NULL DEFAULT 'requested' CHECK (status IN ('requested','received')),
  rider_user_id uuid REFERENCES riders(user_id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (destination <> 'hub' OR hub_id IS NOT NULL)
);
CREATE TABLE return_lines (
  return_id uuid NOT NULL REFERENCES returns(id),
  unit_id uuid NOT NULL REFERENCES units(id),
  disposition text CHECK (disposition IN ('restock','recycle','donate','write_off')),
  PRIMARY KEY (return_id, unit_id)
);

-- 3 Ledger audit: actor and hub on every movement
ALTER TABLE stock_movements ADD COLUMN hub_id uuid REFERENCES hubs(id),
  ADD COLUMN actor_user_id uuid REFERENCES users(id);
CREATE INDEX ON stock_movements (unit_id, id);

CREATE OR REPLACE FUNCTION log_movement() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO stock_movements (unit_id, status, retailer_id, hub_id, actor_user_id)
  VALUES (NEW.id, NEW.status, NEW.retailer_id, NEW.hub_id,
          nullif(current_setting('app.user_id', true), '')::uuid);
  RETURN NEW;
END $$;
DROP TRIGGER units_log ON units;
CREATE TRIGGER units_log AFTER INSERT OR UPDATE OF status, retailer_id, hub_id ON units
  FOR EACH ROW EXECUTE FUNCTION log_movement();

CREATE TABLE stock_audits (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  auditor_user_id uuid NOT NULL REFERENCES users(id),
  expected_units int NOT NULL CHECK (expected_units >= 0),
  scanned_units int NOT NULL CHECK (scanned_units >= 0),
  missing_qr text[] NOT NULL DEFAULT '{}',
  created_at timestamptz NOT NULL DEFAULT now()
);

COMMIT;
