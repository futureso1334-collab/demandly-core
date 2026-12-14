-- Parameterized keyset query examples. Keep cursors stable and always include a unique tiebreaker.

-- Retailer sales feed, newest first. First page omits the cursor predicate.
-- Subsequent pages pass the last row's (sold_at, id) from the previous page.
SELECT id, unit_id, price_paise, sold_at
  FROM sales
 WHERE retailer_id = $1
   AND (sold_at, id) < ($2::timestamptz, $3::uuid)
 ORDER BY sold_at DESC, id DESC
 LIMIT $4;

-- Retailer stock scan, oldest received first.
SELECT id, qr_code, batch_id, status, received_at
  FROM units
 WHERE retailer_id = $1 AND status = 'at_retailer'
   AND (received_at, id) > ($2::timestamptz, $3::uuid)
 ORDER BY received_at, id
 LIMIT $4;

-- Batch stock scan, stable by unit UUID.
SELECT id, qr_code, status
  FROM units
 WHERE batch_id = $1 AND status = $2
   AND id > $3::uuid
 ORDER BY id
 LIMIT $4;

-- Outbox worker: claim a small batch without blocking other workers.
BEGIN;
WITH due AS (
  SELECT id FROM outbox
   WHERE sent_at IS NULL AND next_attempt_at <= now()
   ORDER BY next_attempt_at, id
   LIMIT 100
   FOR UPDATE SKIP LOCKED
)
SELECT o.id, o.adapter, o.dedupe_key, o.payload
  FROM outbox o JOIN due d USING (id)
 ORDER BY o.next_attempt_at, o.id;
-- Worker records attempt/backoff and commits before making network calls.
COMMIT;
