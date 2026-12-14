-- Concurrent indexes: intentionally not wrapped in BEGIN/COMMIT.
-- If interrupted, inspect pg_index.indisvalid; DROP INDEX CONCURRENTLY invalid remnants
-- before retrying because IF NOT EXISTS also sees invalid index names.
CREATE INDEX CONCURRENTLY IF NOT EXISTS sales_retailer_keyset
  ON sales (retailer_id, sold_at DESC, id DESC);
CREATE INDEX CONCURRENTLY IF NOT EXISTS units_retailer_stock_keyset
  ON units (retailer_id, status, received_at, id);
CREATE INDEX CONCURRENTLY IF NOT EXISTS units_batch_status_keyset
  ON units (batch_id, status, id);
CREATE INDEX CONCURRENTLY IF NOT EXISTS wallet_entries_party_currency_kind
  ON wallet_entries (party, party_id, currency_code, kind);
CREATE INDEX CONCURRENTLY IF NOT EXISTS otp_challenges_expiry
  ON otp_challenges (expires_at, id);
CREATE INDEX CONCURRENTLY IF NOT EXISTS otp_challenges_unconsumed
  ON otp_challenges (phone, created_at DESC, id)
  WHERE consumed_at IS NULL;
CREATE INDEX CONCURRENTLY IF NOT EXISTS sessions_expiry
  ON sessions (expires_at, id);
CREATE INDEX CONCURRENTLY IF NOT EXISTS outbox_due_keyset
  ON outbox (next_attempt_at, id) WHERE sent_at IS NULL;
CREATE INDEX CONCURRENTLY IF NOT EXISTS operations_retention
  ON operations (created_at, request_id) WHERE result IS NOT NULL;
CREATE INDEX CONCURRENTLY IF NOT EXISTS webhook_inbox_retention
  ON webhook_inbox (received_at, provider, event_id) WHERE processed_at IS NOT NULL;
