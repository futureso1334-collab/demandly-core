import type { Db } from './db.js';

/**
 * Backend fraud checks for fake or unusual scans. The database already flags suspicious_sale_time.
 * Failed-scan attempts are persisted in PostgreSQL so thresholds are shared across API instances.
 * Flags are written best-effort after the sale transaction, de-duplicated per retailer and kind for an hour.
 */
export class FraudMonitor {
  constructor(private db: Db, private opts = { failWindowMs: 10 * 60_000, failThreshold: 5, velocityWindowMin: 10, velocityThreshold: 30, lowPriceBps: 5000 }) {}

  async flag(retailerId: string, unitId: string | null, kind: string): Promise<void> {
    try {
      await this.db.query(
        `INSERT INTO fraud_flags (retailer_id, unit_id, kind)
         SELECT $1, $2, $3 WHERE NOT EXISTS (
           SELECT 1 FROM fraud_flags WHERE retailer_id = $1 AND kind = $3 AND created_at > now() - interval '1 hour')`,
        [retailerId, unitId, kind]);
    } catch { /* never fail a sale because flagging failed */ }
  }

  /** Call when a scan fails with UNKNOWN_QR or NOT_IN_YOUR_STOCK. */
  async scanFailed(retailerId: string, _nowMs = Date.now()): Promise<boolean> {
    try {
      const r = await this.db.query<{ n: number }>(
        'SELECT record_scan_failure($1, $2::interval)::int AS n',
        [retailerId, `${this.opts.failWindowMs / 1000} seconds`]);
      const reached = (r.rows[0]?.n ?? 0) >= this.opts.failThreshold;
      if (reached) await this.flag(retailerId, null, 'repeated_invalid_scans');
      return reached;
    } catch { return false; }
  }

  /** Call after a successful sale. */
  async afterSale(retailerId: string, unitId: string, pricePaise: number, mrpPaise: number): Promise<void> {
    if (pricePaise * 10000 < mrpPaise * this.opts.lowPriceBps) await this.flag(retailerId, unitId, 'price_far_below_mrp');
    try {
      const r = await this.db.query<{ n: number }>(
        `SELECT count(*)::int AS n FROM sales WHERE retailer_id = $1 AND sold_at > now() - make_interval(mins => $2)`,
        [retailerId, this.opts.velocityWindowMin]);
      if ((r.rows[0]?.n ?? 0) >= this.opts.velocityThreshold) await this.flag(retailerId, unitId, 'sale_velocity');
    } catch { /* best effort */ }
  }
}
