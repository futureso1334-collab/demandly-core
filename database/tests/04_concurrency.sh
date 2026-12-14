#!/usr/bin/env bash
# Parallel sessions against a seeded, DISPOSABLE database (it commits). Uses PGDATABASE.
set -euo pipefail
q() { psql -X -q -tA -v ON_ERROR_STOP=1 "$@"; }
fail() { echo "FAIL: $1"; exit 1; }

IFS='|' read -r R QR1 QR2 PRICE < <(q -c "
  SELECT u.retailer_id, min(u.qr_code), max(u.qr_code), min(p.mrp_paise)
    FROM units u JOIN batches b ON b.id=u.batch_id JOIN products p ON p.id=b.product_id
   WHERE u.status='at_retailer' GROUP BY u.retailer_id HAVING count(*)>=2 ORDER BY u.retailer_id LIMIT 1")

# 20 different sale ids race for one unit
for i in $(seq 20); do
  q -c "SELECT record_sale('$QR1','$R',gen_random_uuid(),$PRICE,now())" >/dev/null 2>&1 &
done; wait
[ "$(q -c "SELECT count(*) FROM sales s JOIN units u ON u.id=s.unit_id WHERE u.qr_code='$QR1'")" = 1 ] || fail "double sale"

# 20 retries of one sale id: all succeed, one sale
CID="$(q -c "SELECT gen_random_uuid()")"; pids=()
for i in $(seq 20); do
  q -c "SELECT record_sale('$QR2','$R','$CID',$PRICE,now())" >/dev/null & pids+=($!)
done
for p in "${pids[@]}"; do wait "$p" || fail "retry raised an error"; done
[ "$(q -c "SELECT count(*) FROM sales WHERE client_sale_id='$CID'")" = 1 ] || fail "retry duplicated"

# 10 copies of one payment webhook
OWED="$(q -c "SELECT -balance_paise FROM wallet_balances WHERE party='retailer' AND party_id='$R'")"
# 10 simultaneous "pay now" taps must share one open settlement
pids=()
for i in $(seq 10); do
  q -c "SELECT create_settlement(gen_random_uuid(),'retailer','$R',$OWED)" >/dev/null & pids+=($!)
done
for p in "${pids[@]}"; do wait "$p" || fail "create raised an error"; done
[ "$(q -c "SELECT count(*) FROM settlements WHERE party='retailer' AND party_id='$R' AND status='pending'")" = 1 ] || fail "two open settlements"
ST="$(q -c "SELECT id FROM settlements WHERE party='retailer' AND party_id='$R' AND status='pending'")"
pids=()
for i in $(seq 10); do
  q -c "SELECT confirm_settlement('$ST','pay_conc_$ST',$OWED,true)" >/dev/null & pids+=($!)
done
for p in "${pids[@]}"; do wait "$p" || fail "webhook raised an error"; done
[ "$(q -c "SELECT count(*) FROM wallet_entries WHERE settlement_id='$ST'")" = 1 ] || fail "double payment"
# 5 further real charges at once: each recorded and refunded, balance stays zero
pids=()
for i in $(seq 5); do
  q -c "SELECT confirm_settlement('$ST','pay_extra_${i}_$ST',$OWED,true)" >/dev/null & pids+=($!)
done
for p in "${pids[@]}"; do wait "$p" || fail "extra payment raised an error"; done
[ "$(q -c "SELECT count(*) FROM refunds WHERE retailer_id='$R' AND amount_paise=$OWED")" = 5 ] || fail "refunds missing"
[ "$(q -c "SELECT balance_paise FROM wallet_balances WHERE party='retailer' AND party_id='$R'")" = 0 ] || fail "balance wrong"
echo "PASS 04_concurrency"
