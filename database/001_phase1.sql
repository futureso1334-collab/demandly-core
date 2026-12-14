-- Demandly Phase 1 | PostgreSQL 15+ | money = integer paise, rates = basis points
BEGIN;

CREATE TYPE user_role AS ENUM ('admin','brand','retailer');
CREATE TYPE approval_status AS ENUM ('pending','approved','suspended');
CREATE TYPE unit_status AS ENUM ('at_brand','in_transit','at_retailer','sold','returned','damaged','expired');
CREATE TYPE party_type AS ENUM ('retailer','brand','platform');
CREATE TYPE entry_kind AS ENUM ('sale_due','sale_revenue','platform_fee','payment','adjustment');
CREATE TYPE settlement_status AS ENUM ('pending','paid','failed');
CREATE TYPE dispute_status AS ENUM ('open','resolved','rejected');

CREATE TABLE users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  phone text NOT NULL UNIQUE,
  name text NOT NULL,
  role user_role NOT NULL,
  language text NOT NULL DEFAULT 'te' CHECK (language IN ('te','hi','en')),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE brands (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL UNIQUE REFERENCES users(id),
  name text NOT NULL,
  gstin text,
  fssai_no text,
  status approval_status NOT NULL DEFAULT 'pending'
);

CREATE TABLE retailers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL UNIQUE REFERENCES users(id),
  shop_name text NOT NULL,
  category text NOT NULL,
  address text NOT NULL,
  pincode text NOT NULL,
  lat double precision,
  lng double precision,
  shop_photo_url text,
  status approval_status NOT NULL DEFAULT 'pending'
);

CREATE TABLE products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  brand_id uuid NOT NULL REFERENCES brands(id),
  sku text NOT NULL,
  name text NOT NULL,
  image_url text,
  mrp_paise bigint NOT NULL CHECK (mrp_paise > 0),
  retailer_margin_bps int NOT NULL CHECK (retailer_margin_bps BETWEEN 0 AND 10000),
  platform_fee_bps int NOT NULL CHECK (platform_fee_bps BETWEEN 0 AND 10000),
  delivery_fee_paise bigint NOT NULL DEFAULT 0 CHECK (delivery_fee_paise >= 0),
  UNIQUE (brand_id, sku)
);

CREATE TABLE batches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id uuid NOT NULL REFERENCES products(id),
  batch_no text NOT NULL,
  mfg_date date NOT NULL,
  expiry_date date,
  UNIQUE (product_id, batch_no),
  CHECK (expiry_date IS NULL OR expiry_date > mfg_date)
);

CREATE TABLE units (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  qr_code text NOT NULL UNIQUE,
  batch_id uuid NOT NULL REFERENCES batches(id),
  retailer_id uuid REFERENCES retailers(id),
  status unit_status NOT NULL DEFAULT 'at_brand',
  received_at timestamptz,
  CHECK (status NOT IN ('in_transit','at_retailer','sold') OR retailer_id IS NOT NULL)
);
CREATE INDEX ON units (retailer_id, status);

CREATE TABLE stock_movements (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  unit_id uuid NOT NULL REFERENCES units(id),
  status unit_status NOT NULL,
  retailer_id uuid REFERENCES retailers(id),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE sales (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  unit_id uuid NOT NULL UNIQUE REFERENCES units(id),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  client_sale_id uuid NOT NULL,
  price_paise bigint NOT NULL,
  retailer_paise bigint NOT NULL,
  platform_paise bigint NOT NULL,
  brand_paise bigint NOT NULL,
  sold_at timestamptz NOT NULL,
  UNIQUE (retailer_id, client_sale_id)
);
CREATE INDEX ON sales (retailer_id, sold_at);

CREATE TABLE settlements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  party party_type NOT NULL CHECK (party <> 'platform'),
  party_id uuid NOT NULL,
  amount_paise bigint NOT NULL CHECK (amount_paise > 0),
  status settlement_status NOT NULL DEFAULT 'pending',
  gateway_ref text UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- balance < 0: party owes money; balance > 0: money owed to party
CREATE TABLE wallet_entries (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  party party_type NOT NULL,
  party_id uuid,
  kind entry_kind NOT NULL,
  amount_paise bigint NOT NULL,
  sale_id uuid REFERENCES sales(id),
  settlement_id uuid UNIQUE REFERENCES settlements(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((party = 'platform') = (party_id IS NULL))
);
CREATE INDEX ON wallet_entries (party, party_id);

CREATE VIEW wallet_balances AS
  SELECT party, party_id, sum(amount_paise)::bigint AS balance_paise
  FROM wallet_entries GROUP BY party, party_id;

CREATE TABLE disputes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  unit_id uuid REFERENCES units(id),
  reason text NOT NULL,
  photo_url text,
  status dispute_status NOT NULL DEFAULT 'open',
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE FUNCTION log_movement() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO stock_movements (unit_id, status, retailer_id)
  VALUES (NEW.id, NEW.status, NEW.retailer_id);
  RETURN NEW;
END $$;
CREATE TRIGGER units_log AFTER INSERT OR UPDATE OF status, retailer_id ON units
  FOR EACH ROW EXECUTE FUNCTION log_movement();

CREATE FUNCTION block_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION '% is append-only', TG_TABLE_NAME;
END $$;
CREATE TRIGGER sales_lock BEFORE UPDATE OR DELETE ON sales
  FOR EACH ROW EXECUTE FUNCTION block_change();
CREATE TRIGGER wallet_lock BEFORE UPDATE OR DELETE ON wallet_entries
  FOR EACH ROW EXECUTE FUNCTION block_change();
CREATE TRIGGER movement_lock BEFORE UPDATE OR DELETE ON stock_movements
  FOR EACH ROW EXECUTE FUNCTION block_change();

-- One atomic, retry-safe sale. Backend must use this, never insert sales directly.
CREATE FUNCTION record_sale(
  p_qr text, p_retailer uuid, p_client_sale uuid,
  p_price bigint, p_sold_at timestamptz
) RETURNS sales LANGUAGE plpgsql AS $$
DECLARE
  u units; p products; b batches; s sales;
  r_amt bigint; f_amt bigint; b_amt bigint;
BEGIN
  SELECT * INTO u FROM units WHERE qr_code = p_qr FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'UNKNOWN_QR'; END IF;

  SELECT * INTO s FROM sales
   WHERE retailer_id = p_retailer AND client_sale_id = p_client_sale;
  IF FOUND THEN
    IF s.unit_id <> u.id THEN RAISE EXCEPTION 'SALE_ID_REUSED'; END IF;
    RETURN s;
  END IF;

  IF u.status = 'sold' THEN RAISE EXCEPTION 'ALREADY_SOLD'; END IF;
  IF u.status <> 'at_retailer' OR u.retailer_id <> p_retailer THEN
    RAISE EXCEPTION 'NOT_IN_YOUR_STOCK';
  END IF;
  PERFORM 1 FROM retailers WHERE id = p_retailer AND status = 'approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'RETAILER_NOT_APPROVED'; END IF;

  SELECT * INTO b FROM batches WHERE id = u.batch_id;
  IF b.expiry_date < (p_sold_at AT TIME ZONE 'Asia/Kolkata')::date THEN
    RAISE EXCEPTION 'EXPIRED';
  END IF;
  SELECT * INTO p FROM products WHERE id = b.product_id;
  IF p_price <= 0 OR p_price > p.mrp_paise THEN RAISE EXCEPTION 'BAD_PRICE'; END IF;

  r_amt := p_price * p.retailer_margin_bps / 10000;
  f_amt := p_price * p.platform_fee_bps / 10000 + p.delivery_fee_paise;
  b_amt := p_price - r_amt - f_amt;
  IF b_amt < 0 THEN RAISE EXCEPTION 'BAD_PRICE'; END IF;

  INSERT INTO sales (unit_id, retailer_id, client_sale_id, price_paise,
                     retailer_paise, platform_paise, brand_paise, sold_at)
  VALUES (u.id, p_retailer, p_client_sale, p_price, r_amt, f_amt, b_amt, p_sold_at)
  RETURNING * INTO s;

  UPDATE units SET status = 'sold' WHERE id = u.id;

  -- Shop collects the cash, so it keeps its margin and owes the rest.
  INSERT INTO wallet_entries (party, party_id, kind, amount_paise, sale_id) VALUES
    ('retailer', p_retailer, 'sale_due', -(p_price - r_amt), s.id),
    ('brand', p.brand_id, 'sale_revenue', b_amt, s.id),
    ('platform', NULL, 'platform_fee', f_amt, s.id);
  RETURN s;
END $$;

COMMIT;
