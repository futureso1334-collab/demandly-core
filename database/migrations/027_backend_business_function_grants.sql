-- Align the backend service role with the database functions used by existing and new API routes.
BEGIN;
GRANT EXECUTE ON FUNCTION
  allocate_fifo(uuid,uuid,integer),
  approve_claim(uuid,uuid,bigint,uuid),
  best_offer(uuid,uuid,bigint,timestamp with time zone),
  brand_payable(uuid,text),
  charge_risk_contribution(uuid,date,bigint),
  cleanup_demandly(integer),
  complete_refund(uuid,text,boolean),
  compute_trust_score(uuid),
  confirm_settlement(uuid,text,bigint,boolean),
  create_batch(uuid,uuid,uuid,text,date,date,integer),
  create_settlement(uuid,party_type,uuid,bigint,text),
  dispatch_units(uuid,uuid,text[],uuid),
  expire_settlements(),
  generate_router_suggestions(),
  next_invoice_no(text,text),
  public_passport(text),
  receive_return(uuid,uuid,text,uuid),
  receive_transfer(uuid,uuid,uuid),
  receive_units(uuid,uuid,text[],uuid),
  record_bundle_sale(uuid,uuid,uuid,text[],timestamp with time zone),
  record_sale(text,uuid,uuid,bigint,timestamp with time zone),
  record_scan_failure(uuid,interval),
  reject_claim(uuid,uuid),
  return_units(uuid,uuid,text[],text,text,uuid,uuid),
  reverse_sale(uuid,uuid,text,uuid),
  review_retailer_kyc(uuid,uuid,approval_status,text),
  setting_int(text),
  transfer_units(uuid,text[],uuid,uuid,uuid,uuid,uuid)
TO demandly_api;
COMMIT;