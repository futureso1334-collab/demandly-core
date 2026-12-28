-- Revalidate product publication and brand approval inside the inventory-locking checkout transaction.
CREATE OR REPLACE FUNCTION place_order(
  p_request uuid, p_customer uuid, p_retailer uuid, p_fulfilment text,
  p_address text, p_items jsonb, p_otp_hash bytea
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; v_order uuid; i record; v_n int; v_total bigint;
BEGIN
  v_res := begin_op(p_request, 'place_order', jsonb_build_array(
    p_customer, p_retailer, p_fulfilment, p_address, p_items, encode(p_otp_hash, 'hex')));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  IF p_fulfilment NOT IN ('pickup','delivery') OR p_otp_hash IS NULL THEN
    RAISE EXCEPTION 'BAD_REQUEST';
  END IF;
  IF p_fulfilment = 'delivery' AND coalesce(length(btrim(p_address)),0) < 8 THEN
    RAISE EXCEPTION 'BAD_REQUEST';
  END IF;
  PERFORM 1 FROM retailers WHERE id = p_retailer AND status = 'approved' FOR NO KEY UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'RETAILER_NOT_APPROVED'; END IF;
  PERFORM 1 FROM users WHERE id = p_customer AND role = 'customer' AND status = 'active';
  IF NOT FOUND THEN RAISE EXCEPTION 'NOT_ALLOWED'; END IF;

  INSERT INTO orders (customer_user_id, retailer_id, fulfilment, delivery_address, otp_hash)
  VALUES (p_customer, p_retailer, p_fulfilment, p_address, p_otp_hash) RETURNING id INTO v_order;

  FOR i IN SELECT product_id, sum(qty)::int AS qty
             FROM jsonb_to_recordset(p_items) AS t(product_id uuid, qty int)
            GROUP BY 1 ORDER BY 1 LOOP
    IF i.qty IS NULL OR i.qty < 1 OR i.qty > 50 THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
    WITH pick AS (
      SELECT u.id, p.mrp_paise
        FROM units u
        JOIN batches b ON b.id = u.batch_id
        JOIN products p ON p.id = b.product_id
        JOIN brands br ON br.id = p.brand_id
       WHERE u.retailer_id = p_retailer
         AND u.status = 'at_retailer'
         AND p.id = i.product_id
         AND p.active = true
         AND br.status = 'approved'
         AND p.currency_code = 'INR'
         AND (b.expiry_date IS NULL OR b.expiry_date > current_date)
         AND NOT EXISTS (SELECT 1 FROM order_items o WHERE o.unit_id = u.id AND o.status = 'reserved')
       ORDER BY b.expiry_date NULLS LAST, u.received_at, u.id
       LIMIT i.qty FOR UPDATE OF u SKIP LOCKED
    )
    INSERT INTO order_items (order_id, unit_id, price_paise)
    SELECT v_order, id, mrp_paise FROM pick;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n < i.qty THEN RAISE EXCEPTION 'OUT_OF_STOCK'; END IF;
  END LOOP;

  SELECT sum(price_paise) INTO v_total FROM order_items WHERE order_id = v_order;
  IF v_total IS NULL OR v_total <= 0 THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  UPDATE orders SET total_paise = v_total WHERE id = v_order;
  RETURN end_op(p_request, jsonb_build_object('order_id', v_order, 'total_paise', v_total));
END $$;
REVOKE EXECUTE ON FUNCTION place_order(uuid,uuid,uuid,text,text,jsonb,bytea) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION place_order(uuid,uuid,uuid,text,text,jsonb,bytea) TO demandly_api,demandly_app;