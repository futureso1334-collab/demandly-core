-- Append-only guards, FK indexes, least-privilege roles.
BEGIN;

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['sale_discounts','sale_reversals','sale_collections','risk_contributions',
                           'partner_commissions','audit_log','finance_repayments'] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION block_change()',
                   t || '_lock', t);
  END LOOP;
  FOREACH t IN ARRAY ARRAY['sales','wallet_entries','stock_movements','sale_discounts','sale_reversals',
                           'sale_collections','risk_contributions','partner_commissions','audit_log',
                           'finance_repayments'] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE TRUNCATE ON %I FOR EACH STATEMENT EXECUTE FUNCTION block_change()',
                   t || '_no_truncate', t);
  END LOOP;
END $$;

-- Index every foreign key that has no full index starting with its columns.
DO $$
DECLARE c record; v_cols text;
BEGIN
  FOR c IN SELECT con.conrelid, con.conkey FROM pg_constraint con
             JOIN pg_namespace n ON n.oid = con.connamespace
            WHERE con.contype = 'f' AND n.nspname = 'public' LOOP
    CONTINUE WHEN EXISTS (
      SELECT 1 FROM pg_index i WHERE i.indrelid = c.conrelid AND i.indpred IS NULL
         AND array_to_string((string_to_array(i.indkey::text, ' '))[1:cardinality(c.conkey)], ',')
             = array_to_string(c.conkey, ','));
    SELECT string_agg(quote_ident(a.attname), ',' ORDER BY k.ord) INTO v_cols
      FROM unnest(c.conkey) WITH ORDINALITY k(attnum, ord)
      JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k.attnum;
    EXECUTE format('CREATE INDEX ON %s (%s)', c.conrelid::regclass, v_cols);
  END LOOP;
END $$;

-- Group roles (no login). Create login users per service and grant one of these.
DO $$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['demandly_app','demandly_kyc','demandly_readonly'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
      EXECUTE format('CREATE ROLE %I NOLOGIN', r);
    END IF;
  END LOOP;
END $$;

REVOKE CREATE ON SCHEMA public FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO demandly_app, demandly_kyc, demandly_readonly;

GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA public TO demandly_app;
GRANT DELETE ON translations, bundle_items, retailer_capacity, partner_retailers TO demandly_app;

-- Written only through functions.
REVOKE INSERT, UPDATE ON
  units, batches, stock_movements, sales, sale_discounts, sale_reversals, sale_collections,
  wallet_entries, settlements, operations, dispatches, dispatch_lines, transfers, transfer_lines,
  returns, return_lines, order_items, orders, risk_contributions, retailer_scores, invoice_sequences
FROM demandly_app;
GRANT UPDATE (gateway_ref) ON settlements TO demandly_app;
GRANT UPDATE (status, rider_user_id) ON orders TO demandly_app;
GRANT UPDATE (rider_user_id) ON returns TO demandly_app;
REVOKE UPDATE ON promotions, claims, feature_flags FROM demandly_app;
REVOKE INSERT ON feature_flags FROM demandly_app;
GRANT UPDATE (name, ends_at, active, budget_paise) ON promotions TO demandly_app;

-- Claims: the app files them; decisions go through approve_claim / reject_claim.
REVOKE INSERT ON claims FROM demandly_app;
GRANT INSERT (retailer_id, unit_id, kind, photo_upload_id, amount_paise) ON claims TO demandly_app;
REVOKE UPDATE ON invoices FROM demandly_app;
GRANT UPDATE (irn) ON invoices TO demandly_app;

CREATE FUNCTION reject_claim(p_claim uuid, p_actor uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE claims SET status = 'rejected', decided_by = p_actor, decided_at = now()
   WHERE id = p_claim AND status = 'open';
  RETURN FOUND;
END $$;
REVOKE EXECUTE ON FUNCTION reject_claim(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION reject_claim(uuid, uuid) TO demandly_app;

-- KYC: the app may submit and see status; only demandly_kyc sees document details.
REVOKE SELECT, INSERT, UPDATE ON retailer_kyc FROM demandly_app;
GRANT INSERT (retailer_id, doc_type, last4, vault_token, upload_id, consent_at) ON retailer_kyc TO demandly_app;
GRANT SELECT (id, retailer_id, doc_type, status, created_at) ON retailer_kyc TO demandly_app;
GRANT SELECT, UPDATE (status) ON retailer_kyc TO demandly_kyc;

GRANT SELECT ON brands, products, batches, hubs, countries, currencies,
  public_stores, public_products, public_brands,
  brand_report, retailer_report, platform_report, cohort_report, pilot_metrics,
  pincode_demand, weekly_report, sell_through_7d TO demandly_readonly;

GRANT EXECUTE ON FUNCTION
  record_sale(text, uuid, uuid, bigint, timestamptz),
  record_bundle_sale(uuid, uuid, uuid, text[], timestamptz),
  reverse_sale(uuid, uuid, text, uuid),
  create_batch(uuid, uuid, uuid, text, date, date, int),
  dispatch_units(uuid, uuid, text[], uuid),
  receive_units(uuid, uuid, text[], uuid),
  transfer_units(uuid, text[], uuid, uuid, uuid, uuid, uuid),
  receive_transfer(uuid, uuid, uuid),
  return_units(uuid, uuid, text[], text, text, uuid, uuid),
  receive_return(uuid, uuid, text, uuid),
  allocate_fifo(uuid, uuid, int),
  create_settlement(uuid, party_type, uuid, bigint, text),
  confirm_settlement(uuid, text, bigint, boolean),
  brand_payable(uuid, text),
  place_order(uuid, uuid, uuid, text, text, jsonb, bytea),
  cancel_order(uuid, uuid),
  complete_order_sale(uuid, uuid, bytea, uuid, timestamptz),
  charge_risk_contribution(uuid, date, bigint),
  approve_claim(uuid, uuid, bigint, uuid),
  generate_router_suggestions(),
  compute_trust_score(uuid),
  next_invoice_no(text, text),
  public_passport(text),
  create_otp(text, bytea),
  verify_otp(text, bytea),
  setting_int(text),
  best_offer(uuid, uuid, bigint, timestamptz),
  contains_aadhaar(text)
TO demandly_app;
GRANT EXECUTE ON FUNCTION setting_int(text), contains_aadhaar(text) TO demandly_kyc, demandly_readonly;

COMMIT;
