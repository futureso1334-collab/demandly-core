-- Atomic, retry-safe stock operations. Lock order everywhere: operation, retailer, units by id.
BEGIN;

CREATE FUNCTION lock_units(p_qrs text[]) RETURNS uuid[] LANGUAGE plpgsql AS $$
DECLARE v_ids uuid[]; v_want int;
BEGIN
  SELECT count(DISTINCT q) INTO v_want FROM unnest(p_qrs) q;
  IF v_want = 0 THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  PERFORM 1 FROM units WHERE qr_code = ANY(p_qrs) ORDER BY id FOR UPDATE;
  SELECT array_agg(id ORDER BY id) INTO v_ids FROM units WHERE qr_code = ANY(p_qrs);
  IF coalesce(cardinality(v_ids), 0) <> v_want THEN RAISE EXCEPTION 'UNKNOWN_QR'; END IF;
  IF EXISTS (SELECT 1 FROM order_items WHERE unit_id = ANY(v_ids) AND status = 'reserved') THEN
    RAISE EXCEPTION 'UNIT_RESERVED';
  END IF;
  RETURN v_ids;
END $$;

-- Enforces approval, total limit and per-brand capacity for units about to be sent.
CREATE FUNCTION check_stock_limit(p_retailer uuid, p_ids uuid[]) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE v_max bigint;
BEGIN
  PERFORM 1 FROM retailers WHERE id = p_retailer AND status = 'approved' FOR NO KEY UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'RETAILER_NOT_APPROVED'; END IF;
  v_max := coalesce((SELECT max_units FROM retailer_limits WHERE retailer_id = p_retailer),
                    setting_int('stock.default_limit_units'));
  IF (SELECT count(*) FROM units WHERE retailer_id = p_retailer
        AND status IN ('in_transit','at_retailer')) + cardinality(p_ids) > v_max THEN
    RAISE EXCEPTION 'STOCK_LIMIT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM retailer_capacity c
     WHERE c.retailer_id = p_retailer
       AND EXISTS (SELECT 1 FROM units u JOIN batches b ON b.id = u.batch_id
                     JOIN products p ON p.id = b.product_id
                    WHERE u.id = ANY(p_ids) AND p.brand_id = c.brand_id)
       AND (SELECT count(*) FROM units u JOIN batches b ON b.id = u.batch_id
              JOIN products p ON p.id = b.product_id
             WHERE p.brand_id = c.brand_id
               AND (u.id = ANY(p_ids) OR (u.retailer_id = p_retailer
                    AND u.status IN ('in_transit','at_retailer')))) > c.max_units
  ) THEN RAISE EXCEPTION 'CAPACITY_EXCEEDED'; END IF;
END $$;

-- Module 1: batch and QR generation (POST /products/:id/batches)
CREATE FUNCTION create_batch(p_request uuid, p_brand uuid, p_product uuid, p_batch_no text,
  p_mfg date, p_expiry date, p_qty int) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; v_batch uuid; v_qrs jsonb;
BEGIN
  v_res := begin_op(p_request, 'create_batch',
    jsonb_build_array(p_brand, p_product, p_batch_no, p_mfg, p_expiry, p_qty));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  IF p_qty IS NULL OR p_qty < 1 OR p_qty > 10000 THEN RAISE EXCEPTION 'BAD_REQUEST'; END IF;
  PERFORM 1 FROM products p JOIN brands b ON b.id = p.brand_id
   WHERE p.id = p_product AND b.id = p_brand AND b.status = 'approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'NOT_ALLOWED'; END IF;
  INSERT INTO batches (product_id, batch_no, mfg_date, expiry_date)
  VALUES (p_product, p_batch_no, p_mfg, p_expiry) RETURNING id INTO v_batch;
  WITH made AS (
    INSERT INTO units (qr_code, batch_id)
    SELECT 'DM' || replace(gen_random_uuid()::text, '-', ''), v_batch
      FROM generate_series(1, p_qty)
    RETURNING qr_code)
  SELECT jsonb_agg(qr_code) INTO v_qrs FROM made;
  RETURN end_op(p_request, jsonb_build_object('batch_id', v_batch, 'qr_codes', v_qrs));
END $$;

CREATE FUNCTION dispatch_units(p_request uuid, p_retailer uuid, p_qrs text[], p_actor uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; v_ids uuid[]; v_doc uuid;
BEGIN
  v_res := begin_op(p_request, 'dispatch', jsonb_build_array(p_retailer, p_qrs, p_actor));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  PERFORM set_config('app.user_id', coalesce(p_actor::text, ''), true);
  PERFORM 1 FROM retailers WHERE id = p_retailer FOR NO KEY UPDATE;
  v_ids := lock_units(p_qrs);
  IF EXISTS (SELECT 1 FROM units WHERE id = ANY(v_ids)
              AND (status <> 'at_brand' OR transfer_id IS NOT NULL)) THEN
    RAISE EXCEPTION 'NOT_AVAILABLE';
  END IF;
  IF EXISTS (SELECT 1 FROM units u JOIN batches b ON b.id = u.batch_id
               JOIN products p ON p.id = b.product_id
              WHERE u.id = ANY(v_ids) AND b.expiry_date <
                    current_date + p.min_remaining_days) THEN
    RAISE EXCEPTION 'EXPIRED';
  END IF;
  PERFORM check_stock_limit(p_retailer, v_ids);
  INSERT INTO dispatches (retailer_id, created_by) VALUES (p_retailer, p_actor) RETURNING id INTO v_doc;
  INSERT INTO dispatch_lines (dispatch_id, unit_id) SELECT v_doc, unnest(v_ids);
  UPDATE units SET status = 'in_transit', retailer_id = p_retailer, hub_id = NULL WHERE id = ANY(v_ids);
  RETURN end_op(p_request, jsonb_build_object('dispatch_id', v_doc, 'units', cardinality(v_ids),
                                              'status', 'in_transit'));
END $$;

CREATE FUNCTION receive_units(p_request uuid, p_retailer uuid, p_qrs text[], p_actor uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; v_ids uuid[];
BEGIN
  v_res := begin_op(p_request, 'receive', jsonb_build_array(p_retailer, p_qrs, p_actor));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  PERFORM set_config('app.user_id', coalesce(p_actor::text, ''), true);
  v_ids := lock_units(p_qrs);
  IF EXISTS (SELECT 1 FROM units WHERE id = ANY(v_ids)
              AND (status <> 'in_transit' OR retailer_id IS DISTINCT FROM p_retailer)) THEN
    RAISE EXCEPTION 'NOT_IN_TRANSIT_TO_YOU';
  END IF;
  UPDATE transfers SET status = 'received'
   WHERE id IN (SELECT transfer_id FROM units WHERE id = ANY(v_ids))
     AND NOT EXISTS (SELECT 1 FROM units u WHERE u.transfer_id = transfers.id AND u.id <> ALL(v_ids));
  UPDATE dispatch_lines SET received_at = now() WHERE unit_id = ANY(v_ids) AND received_at IS NULL;
  UPDATE units SET status = 'at_retailer', received_at = now(), transfer_id = NULL WHERE id = ANY(v_ids);
  RETURN end_op(p_request, jsonb_build_object('units', cardinality(v_ids), 'status', 'at_retailer'));
END $$;

-- Source: hub, retailer, or both NULL (brand). Destination: exactly one of hub or retailer.
CREATE FUNCTION transfer_units(p_request uuid, p_qrs text[], p_from_hub uuid, p_from_retailer uuid,
  p_to_hub uuid, p_to_retailer uuid, p_actor uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; v_ids uuid[]; v_doc uuid;
BEGIN
  v_res := begin_op(p_request, 'transfer', jsonb_build_array(
    p_qrs, p_from_hub, p_from_retailer, p_to_hub, p_to_retailer, p_actor));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  IF num_nonnulls(p_to_hub, p_to_retailer) <> 1 OR num_nonnulls(p_from_hub, p_from_retailer) > 1 THEN
    RAISE EXCEPTION 'BAD_REQUEST';
  END IF;
  PERFORM set_config('app.user_id', coalesce(p_actor::text, ''), true);
  PERFORM 1 FROM retailers WHERE id = p_to_retailer FOR NO KEY UPDATE;
  v_ids := lock_units(p_qrs);
  IF EXISTS (SELECT 1 FROM units WHERE id = ANY(v_ids) AND (
       transfer_id IS NOT NULL
       OR (p_from_retailer IS NOT NULL AND (status <> 'at_retailer' OR retailer_id IS DISTINCT FROM p_from_retailer))
       OR (p_from_retailer IS NULL AND (status <> 'at_brand' OR hub_id IS DISTINCT FROM p_from_hub)))) THEN
    RAISE EXCEPTION 'NOT_AVAILABLE';
  END IF;
  IF p_to_retailer IS NOT NULL THEN PERFORM check_stock_limit(p_to_retailer, v_ids); END IF;
  INSERT INTO transfers (from_hub_id, from_retailer_id, to_hub_id, to_retailer_id, created_by)
  VALUES (p_from_hub, p_from_retailer, p_to_hub, p_to_retailer, p_actor) RETURNING id INTO v_doc;
  INSERT INTO transfer_lines (transfer_id, unit_id) SELECT v_doc, unnest(v_ids);
  IF p_to_retailer IS NOT NULL THEN   -- retailer confirms with receive_units
    UPDATE units SET status = 'in_transit', retailer_id = p_to_retailer, hub_id = NULL,
           transfer_id = v_doc WHERE id = ANY(v_ids);
  ELSE                                -- hub confirms with receive_transfer
    UPDATE units SET status = 'at_brand', retailer_id = NULL, hub_id = NULL,
           transfer_id = v_doc WHERE id = ANY(v_ids);
  END IF;
  RETURN end_op(p_request, jsonb_build_object('transfer_id', v_doc, 'units', cardinality(v_ids)));
END $$;

CREATE FUNCTION receive_transfer(p_request uuid, p_transfer uuid, p_actor uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; t transfers; v_n int;
BEGIN
  v_res := begin_op(p_request, 'receive_transfer', jsonb_build_array(p_transfer, p_actor));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  PERFORM set_config('app.user_id', coalesce(p_actor::text, ''), true);
  SELECT * INTO t FROM transfers WHERE id = p_transfer FOR UPDATE;
  IF NOT FOUND OR t.status <> 'in_transit' OR t.to_hub_id IS NULL THEN RAISE EXCEPTION 'NOT_AVAILABLE'; END IF;
  PERFORM 1 FROM units WHERE transfer_id = p_transfer ORDER BY id FOR UPDATE;
  UPDATE units SET hub_id = t.to_hub_id, transfer_id = NULL WHERE transfer_id = p_transfer;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  UPDATE transfers SET status = 'received' WHERE id = p_transfer;
  RETURN end_op(p_request, jsonb_build_object('transfer_id', p_transfer, 'units', v_n));
END $$;

CREATE FUNCTION return_units(p_request uuid, p_retailer uuid, p_qrs text[], p_reason text,
  p_destination text, p_hub uuid, p_actor uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; v_ids uuid[]; v_doc uuid; v_status unit_status;
BEGIN
  v_res := begin_op(p_request, 'return', jsonb_build_array(
    p_retailer, p_qrs, p_reason, p_destination, p_hub, p_actor));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  PERFORM set_config('app.user_id', coalesce(p_actor::text, ''), true);
  v_ids := lock_units(p_qrs);
  -- A unit whose sale was reversed is back in the shop and may also be returned, once.
  IF EXISTS (SELECT 1 FROM units u WHERE u.id = ANY(v_ids)
              AND (u.retailer_id IS DISTINCT FROM p_retailer OR NOT (
                u.status = 'at_retailer' OR (u.status = 'returned'
                  AND EXISTS (SELECT 1 FROM sales s JOIN sale_reversals v ON v.sale_id = s.id
                               WHERE s.unit_id = u.id)
                  AND NOT EXISTS (SELECT 1 FROM return_lines l WHERE l.unit_id = u.id))))) THEN
    RAISE EXCEPTION 'NOT_IN_YOUR_STOCK';
  END IF;
  v_status := CASE p_reason WHEN 'damaged' THEN 'damaged'
                            WHEN 'expired' THEN 'expired' ELSE 'returned' END;
  INSERT INTO returns (retailer_id, reason, destination, hub_id)
  VALUES (p_retailer, p_reason, p_destination, p_hub) RETURNING id INTO v_doc;
  INSERT INTO return_lines (return_id, unit_id) SELECT v_doc, unnest(v_ids);
  UPDATE units SET status = v_status WHERE id = ANY(v_ids);
  RETURN end_op(p_request, jsonb_build_object('return_id', v_doc, 'units', cardinality(v_ids)));
END $$;

CREATE FUNCTION receive_return(p_request uuid, p_return uuid, p_disposition text, p_actor uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_res jsonb; r returns; v_ids uuid[];
BEGIN
  v_res := begin_op(p_request, 'receive_return', jsonb_build_array(p_return, p_disposition, p_actor));
  IF v_res IS NOT NULL THEN RETURN v_res; END IF;
  PERFORM set_config('app.user_id', coalesce(p_actor::text, ''), true);
  SELECT * INTO r FROM returns WHERE id = p_return FOR UPDATE;
  IF NOT FOUND OR r.status <> 'requested' THEN RAISE EXCEPTION 'NOT_AVAILABLE'; END IF;
  SELECT array_agg(unit_id) INTO v_ids FROM return_lines WHERE return_id = p_return;
  PERFORM 1 FROM units WHERE id = ANY(v_ids) ORDER BY id FOR UPDATE;
  IF p_disposition = 'restock' THEN
    IF EXISTS (SELECT 1 FROM units u JOIN batches b ON b.id = u.batch_id
                WHERE u.id = ANY(v_ids) AND (u.status <> 'returned' OR b.expiry_date < current_date
                      OR EXISTS (SELECT 1 FROM sales s WHERE s.unit_id = u.id))) THEN
      RAISE EXCEPTION 'RESTOCK_NOT_ALLOWED';
    END IF;
    UPDATE units SET status = 'at_brand', retailer_id = NULL, hub_id = r.hub_id,
           received_at = NULL WHERE id = ANY(v_ids);
  ELSIF p_disposition = 'donate' THEN
    IF EXISTS (SELECT 1 FROM units u JOIN batches b ON b.id = u.batch_id WHERE u.id = ANY(v_ids)
                AND (u.status <> 'returned' OR b.expiry_date < current_date)) THEN
      RAISE EXCEPTION 'DONATE_NOT_ALLOWED';
    END IF;
    UPDATE units SET status = 'donated', retailer_id = NULL WHERE id = ANY(v_ids);
  ELSIF p_disposition = 'recycle' THEN
    UPDATE units SET status = 'recycled', retailer_id = NULL WHERE id = ANY(v_ids);
  ELSIF p_disposition IS DISTINCT FROM 'write_off' THEN
    RAISE EXCEPTION 'BAD_REQUEST';
  END IF;
  UPDATE return_lines SET disposition = p_disposition WHERE return_id = p_return;
  UPDATE returns SET status = 'received' WHERE id = p_return;
  RETURN end_op(p_request, jsonb_build_object('return_id', p_return, 'disposition', p_disposition));
END $$;

-- Module 5: first-expiry, first-out pick list
CREATE FUNCTION allocate_fifo(p_product uuid, p_hub uuid, p_qty int)
RETURNS TABLE (qr_code text, expiry_date date) LANGUAGE sql STABLE AS $$
  SELECT u.qr_code, b.expiry_date FROM units u
    JOIN batches b ON b.id = u.batch_id JOIN products p ON p.id = b.product_id
   WHERE p.id = p_product AND u.status = 'at_brand' AND u.transfer_id IS NULL
     AND u.hub_id IS NOT DISTINCT FROM p_hub
     AND (b.expiry_date IS NULL OR b.expiry_date >= current_date + p.min_remaining_days)
   ORDER BY b.expiry_date NULLS LAST, b.mfg_date, u.id LIMIT greatest(p_qty, 0)
$$;

COMMIT;
