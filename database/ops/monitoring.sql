-- Demandly operational monitoring. Run with a read-only monitoring role.
-- Alert thresholds are initial defaults; tune from measured baselines.

-- 1. Wallet snapshot drift: must return zero rows.
SELECT * FROM wallet_balance_reconciliation WHERE difference_paise <> 0;

-- 2. Outbox backlog and oldest unsent age. Alert if count > 1,000 or age > 5 minutes.
SELECT count(*) AS pending,
       max(now() - next_attempt_at) AS oldest_due_age
  FROM outbox_monitoring WHERE sent_at IS NULL AND next_attempt_at <= now();

-- 3. Expired pending retailer settlements. Alert if any remain > 5 minutes past expiry.
SELECT count(*) AS expired_but_pending,
       min(expires_at) AS oldest_expiry
  FROM settlement_monitoring
 WHERE status = 'pending' AND expires_at < now() - interval '5 minutes';

-- 4. Long-running / idle-in-transaction sessions. Alert > 30 seconds idle in transaction.
SELECT pid, usename, application_name, state,
       now() - xact_start AS transaction_age,
       wait_event_type, wait_event, left(query, 300) AS query
  FROM pg_stat_activity
 WHERE datname = current_database()
   AND (state = 'idle in transaction' AND now() - state_change > interval '30 seconds'
        OR state = 'active' AND now() - query_start > interval '30 seconds')
 ORDER BY xact_start NULLS LAST;

-- 5. Lock waits. Alert if any transaction waits > 5 seconds.
SELECT a.pid, a.usename, now() - a.query_start AS waiting_for,
       pg_blocking_pids(a.pid) AS blocking_pids, left(a.query, 300) AS query
  FROM pg_stat_activity a
 WHERE cardinality(pg_blocking_pids(a.pid)) > 0;

-- 6. Table churn / vacuum health. Alert when dead tuples > 20% and analyze is stale.
SELECT relname, n_live_tup, n_dead_tup,
       round(100.0 * n_dead_tup / greatest(n_live_tup + n_dead_tup, 1), 1) AS dead_pct,
       last_autovacuum, last_autoanalyze
  FROM pg_stat_user_tables
 WHERE n_dead_tup > 10000
 ORDER BY n_dead_tup DESC;

-- 7. OTP abuse / backlog. Alert on many unconsumed recent challenges per phone.
SELECT phone_suffix, count(*) AS outstanding,
       max(created_at) AS latest
  FROM otp_monitoring
 WHERE expires_at > now()
 GROUP BY phone_suffix HAVING count(*) >= 3;

-- 8. Backup/WAL archive health. Alert if last archived WAL is > 5 minutes old.
SELECT archived_count, last_archived_wal, last_archived_time,
       failed_count, last_failed_wal, last_failed_time
  FROM pg_stat_archiver;

-- 9. Keyset page plan for the production retailer feed; substitute a real retailer UUID.
-- EXPLAIN (ANALYZE, BUFFERS) SELECT id, sold_at, price_paise FROM sales
--  WHERE retailer_id = '<retailer-uuid>'
--    AND (sold_at, id) < ('<cursor-sold-at>', '<cursor-sale-id>')
--  ORDER BY sold_at DESC, id DESC LIMIT 50;
