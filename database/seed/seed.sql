-- Development data only: 1 city (Hyderabad), 10 brands, 30 retailers. Run once on a fresh database.
\set ON_ERROR_STOP on
BEGIN;
INSERT INTO users (phone, name, role) VALUES ('+910000000001', 'Seed Admin', 'admin');
INSERT INTO users (phone, name, role) VALUES
  ('+910000000002', 'Seed Rider', 'rider'), ('+910000000003', 'Seed Customer', 'customer'),
  ('+910000000004', 'Seed Partner', 'partner');
INSERT INTO hubs (name, city, pincode, lat, lng)
VALUES ('Hyderabad Micro-hub', 'Hyderabad', '500032', 17.4401, 78.3489);
INSERT INTO riders (user_id, hub_id)
SELECT u.id, h.id FROM users u CROSS JOIN hubs h WHERE u.phone = '+910000000002';
INSERT INTO partners (user_id, name, hub_id, commission_bps, status)
SELECT u.id, u.name, h.id, 200, 'approved' FROM users u CROSS JOIN hubs h WHERE u.phone = '+910000000004';

DO $$
DECLARE i int; j int; v_user uuid; v_brand uuid; v_product uuid; v_retailer uuid; v_hub uuid;
        v_admin uuid; v_qrs text[]; v_qr text;
BEGIN
  SELECT id INTO v_hub FROM hubs LIMIT 1;
  SELECT id INTO v_admin FROM users WHERE phone = '+910000000001';
  FOR i IN 1..10 LOOP
    INSERT INTO users (phone, name, role)
    VALUES ('+91000010' || lpad(i::text, 4, '0'), 'Brand Owner ' || i, 'brand') RETURNING id INTO v_user;
    INSERT INTO brands (user_id, name, status, is_local)
    VALUES (v_user, 'Seed Brand ' || lpad(i::text, 2, '0'), 'approved', i <= 5) RETURNING id INTO v_brand;
    FOR j IN 1..2 LOOP
      INSERT INTO products (brand_id, sku, name, mrp_paise, retailer_margin_bps, platform_fee_bps)
      VALUES (v_brand, 'SKU-' || j, 'Brand ' || i || ' Product ' || j, 5000 + 500 * i + 100 * j, 2000, 500)
      RETURNING id INTO v_product;
      PERFORM create_batch(md5('seed:batch:' || i || ':' || j)::uuid, v_brand, v_product,
                           'B1', current_date - 10, current_date + 180, 30);
    END LOOP;
  END LOOP;

  FOR i IN 1..30 LOOP
    INSERT INTO users (phone, name, role)
    VALUES ('+91000020' || lpad(i::text, 4, '0'), 'Shopkeeper ' || i, 'retailer') RETURNING id INTO v_user;
    INSERT INTO retailers (user_id, shop_name, category, address, pincode, city, hub_id, lat, lng, status)
    VALUES (v_user, 'Seed Kirana ' || i, 'kirana', 'Street ' || i,
            (ARRAY['500032','500081','500084'])[1 + i % 3], 'Hyderabad', v_hub,
            17.40 + i * 0.002, 78.34 + i * 0.002, 'approved')
    RETURNING id INTO v_retailer;

    SELECT p.id INTO v_product FROM products p JOIN brands b ON b.id = p.brand_id
     ORDER BY b.name, p.sku OFFSET (i % 20) LIMIT 1;
    SELECT array_agg(a.qr_code) INTO v_qrs FROM allocate_fifo(v_product, NULL, 10) a;
    PERFORM dispatch_units(md5('seed:dispatch:' || i)::uuid, v_retailer, v_qrs, v_admin);
    PERFORM receive_units(md5('seed:receive:' || i)::uuid, v_retailer, v_qrs, v_user);

    IF i <= 10 THEN
      FOREACH v_qr IN ARRAY v_qrs[1:3] LOOP
        PERFORM record_sale(v_qr, v_retailer, md5('seed:sale:' || v_qr)::uuid,
                            (SELECT mrp_paise FROM products WHERE id = v_product), now());
      END LOOP;
    END IF;
  END LOOP;
END $$;
COMMIT;
