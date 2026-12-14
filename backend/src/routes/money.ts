import type { FastifyInstance } from 'fastify';
import type { Ctx } from '../context.js';
import { AppError } from '../errors.js';
import { me } from '../auth.js';
import { decodeCursor, encodeCursor, istDayStartSql, listQuery, requestId } from '../util.js';

const esc = (s: string) => s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]!));

export async function moneyRoutes(app: FastifyInstance, ctx: Ctx) {
  const cur = ctx.cfg.defaultCurrency;

  app.get('/home', { preHandler: ctx.auth.requireRole('retailer') }, async (req) => {
    const rid = me(req).retailerId!;
    const [today, bal, expiring, transit, overdue] = await Promise.all([
      ctx.db.query<{ v: number }>(
        `SELECT coalesce(sum(s.price_paise),0)::bigint AS v FROM sales s
          WHERE s.retailer_id = $1 AND s.sold_at >= ${istDayStartSql}
            AND NOT EXISTS (SELECT 1 FROM sale_reversals r WHERE r.sale_id = s.id)`, [rid]),
      ctx.db.query<{ v: number }>(`SELECT coalesce(sum(amount_paise),0)::bigint AS v FROM wallet_entries WHERE party='retailer' AND party_id=$1 AND currency_code=$2`, [rid, cur]),
      ctx.db.query<{ n: number }>(
        `SELECT count(*)::int AS n FROM units u JOIN batches b ON b.id=u.batch_id
          WHERE u.retailer_id=$1 AND u.status='at_retailer' AND b.expiry_date <= (now() AT TIME ZONE 'Asia/Kolkata')::date + 14`, [rid]),
      ctx.db.query<{ n: number }>(`SELECT count(*)::int AS n FROM units WHERE retailer_id=$1 AND status='in_transit'`, [rid]),
      ctx.db.query<{ overdue_paise: number; oldest_unpaid_sale: string }>(`SELECT overdue_paise, oldest_unpaid_sale FROM overdue_retailers WHERE retailer_id=$1`, [rid]),
    ]);
    const alerts: Record<string, unknown>[] = [];
    if (overdue.rows[0]) alerts.push({ kind: 'payment_overdue', overdue_paise: overdue.rows[0].overdue_paise, since: overdue.rows[0].oldest_unpaid_sale });
    if (transit.rows[0].n > 0) alerts.push({ kind: 'receive_pending', units: transit.rows[0].n });
    if (expiring.rows[0].n > 0) alerts.push({ kind: 'expiring_soon', units: expiring.rows[0].n, within_days: 14 });
    return { today_sales_paise: today.rows[0].v, balance_paise: bal.rows[0].v, currency_code: cur, alerts };
  });

  app.get('/wallet', { preHandler: ctx.auth.requireRole('retailer', 'brand'), schema: { querystring: listQuery } }, async (req) => {
    const p = me(req);
    const q = req.query as { cursor?: string; limit: number };
    const party = p.role === 'brand' ? 'brand' : 'retailer';
    const partyId = p.role === 'brand' ? p.brandId : p.retailerId;
    const before = decodeCursor<{ id: number }>(q.cursor)?.id ?? null;
    const [bal, rows, payable] = await Promise.all([
      ctx.db.query<{ v: number }>(`SELECT coalesce(sum(amount_paise),0)::bigint AS v FROM wallet_entries WHERE party=$1 AND party_id=$2 AND currency_code=$3`, [party, partyId, cur]),
      ctx.db.query(
        `SELECT id, kind, amount_paise, currency_code, sale_id, settlement_id, created_at FROM wallet_entries
          WHERE party=$1 AND party_id=$2 AND currency_code=$3 AND ($4::bigint IS NULL OR id < $4)
          ORDER BY id DESC LIMIT $5`, [party, partyId, cur, before, q.limit + 1]),
      p.role === 'brand' ? ctx.db.query<{ v: number }>('SELECT brand_payable($1,$2) AS v', [partyId, cur]) : Promise.resolve(null),
    ]);
    const entries = rows.rows.slice(0, q.limit) as { id: number }[];
    return {
      balance_paise: bal.rows[0].v, currency_code: cur,
      ...(payable ? { payable_paise: payable.rows[0].v } : {}),
      entries, next_cursor: rows.rows.length > q.limit ? encodeCursor({ id: entries[entries.length - 1].id }) : null,
    };
  });

  const SETTLEMENT_COLS = 'id, party, party_id, amount_paise, currency_code, status, gateway_ref, created_at, confirmed_at';

  app.get('/settlements', { preHandler: ctx.auth.requireRole('retailer', 'brand', 'admin'), schema: { querystring: listQuery } }, async (req) => {
    const p = me(req);
    const q = req.query as { cursor?: string; limit: number };
    const before = decodeCursor<{ t: string; id: string }>(q.cursor);
    const party = p.role === 'admin' ? null : p.role;
    const partyId = p.role === 'brand' ? p.brandId : p.role === 'retailer' ? p.retailerId : null;
    const r = await ctx.db.query(
      `SELECT ${SETTLEMENT_COLS} FROM settlements
        WHERE ($1::party_type IS NULL OR (party = $1 AND party_id = $2))
          AND ($3::timestamptz IS NULL OR (created_at, id) < ($3, $4::uuid))
        ORDER BY created_at DESC, id DESC LIMIT $5`, [party, partyId, before?.t ?? null, before?.id ?? null, q.limit + 1]);
    const items = r.rows.slice(0, q.limit) as { created_at: string; id: string }[];
    return { items, next_cursor: r.rows.length > q.limit ? encodeCursor({ t: items[items.length - 1].created_at, id: items[items.length - 1].id }) : null };
  });

  app.post('/settlements', {
    preHandler: ctx.auth.requireRole('retailer'),
    schema: { body: { type: 'object', required: ['amount_paise'], additionalProperties: false, properties: { amount_paise: { type: 'integer', minimum: 1, maximum: 100_000_000_00 } } } },
  }, async (req, reply) => {
    const reqId = requestId(req.headers);
    const rid = me(req).retailerId!;
    const { amount_paise } = req.body as { amount_paise: number };

    // Step 1: create the settlement in the database (idempotent per request id).
    const sid = await ctx.db.tx(async (c) => {
      await c.query(`SELECT pg_advisory_xact_lock(hashtextextended($1, 0))`, [`settle:${rid}`]);
      const seen = await c.query('SELECT 1 FROM operations WHERE request_id = $1', [reqId]);
      if (!seen.rows[0]) {
        // Pending settlements do not reduce what is owed (the database does not guard this: see DB_CHANGES.md).
        // Do not let a shop open payments that together exceed the debt. Payments abandoned for over an hour stop counting.
        const pend = await c.query<{ v: number }>(`SELECT coalesce(sum(amount_paise),0)::bigint AS v FROM settlements WHERE party='retailer' AND party_id=$1 AND status='pending' AND currency_code=$2 AND created_at > now() - interval '1 hour'`, [rid, cur]);
        const owed = await c.query<{ v: number }>(`SELECT greatest(-coalesce(sum(amount_paise),0),0)::bigint AS v FROM wallet_entries WHERE party='retailer' AND party_id=$1 AND currency_code=$2`, [rid, cur]);
        if (amount_paise + pend.rows[0].v > owed.rows[0].v) throw new AppError('BAD_AMOUNT', 'This amount, with your open payments, is more than you owe.');
      }
      const r = await c.query<{ r: { settlement_id: string } }>('SELECT create_settlement($1,$2,$3,$4,$5) AS r', [reqId, 'retailer', rid, amount_paise, cur]);
      return r.rows[0].r.settlement_id;
    });

    // Step 2: create the gateway order once and store its id in gateway_ref (a retry reuses it).
    const row = await ctx.db.query<{ status: string; gateway_ref: string | null; amount_paise: number }>('SELECT status, gateway_ref, amount_paise FROM settlements WHERE id = $1', [sid]);
    let ref = row.rows[0].gateway_ref;
    if (!ref && row.rows[0].status === 'pending') {
      const order = await ctx.gateway.createOrder({ amount_paise: row.rows[0].amount_paise, currency: cur, receipt: sid });
      const upd = await ctx.db.query<{ gateway_ref: string }>(
        `UPDATE settlements SET gateway_ref = $2 WHERE id = $1 AND gateway_ref IS NULL RETURNING gateway_ref`, [sid, order.order_id]);
      ref = upd.rows[0]?.gateway_ref ?? (await ctx.db.query<{ gateway_ref: string }>('SELECT gateway_ref FROM settlements WHERE id = $1', [sid])).rows[0].gateway_ref;
    }
    const settlement = (await ctx.db.query(`SELECT ${SETTLEMENT_COLS} FROM settlements WHERE id = $1`, [sid])).rows[0];
    return reply.code(201).send({ settlement, payment_url: settlement.status === 'pending' ? ctx.gateway.paymentUrl(sid) : null });
  });
}

/** Hosted page that opens Razorpay checkout for a pending settlement. The id is an unguessable UUID; it shows only the amount. */
export async function payPageRoute(app: FastifyInstance, ctx: Ctx) {
  app.get('/pay/:id', { schema: { params: { type: 'object', required: ['id'], properties: { id: { type: 'string', format: 'uuid' } } } } }, async (req, reply) => {
    const r = await ctx.db.query<{ amount_paise: number; gateway_ref: string | null; status: string; currency_code: string }>(
      `SELECT amount_paise, gateway_ref, status, currency_code FROM settlements WHERE id = $1`, [(req.params as { id: string }).id]);
    const s = r.rows[0];
    if (!s || !s.gateway_ref || s.status !== 'pending') throw new AppError('NOT_FOUND', 'No payment is waiting here.');
    const mock = ctx.cfg.razorpayMode === 'mock';
    const body = mock
      ? `<p>Mock payment mode. Order <code>${esc(s.gateway_ref)}</code> for ${(s.amount_paise / 100).toFixed(2)} ${esc(s.currency_code)}.</p><p>Complete it with <code>npm run mock-pay -- ${esc(s.gateway_ref)} ${s.amount_paise}</code>.</p>`
      : `<script src="https://checkout.razorpay.com/v1/checkout.js"></script>
         <script>new Razorpay({key:${JSON.stringify(ctx.gateway.checkoutKeyId())},order_id:${JSON.stringify(s.gateway_ref)},amount:${s.amount_paise},currency:${JSON.stringify(s.currency_code)},name:"Demandly"}).open();</script>`;
    return reply.header('content-type', 'text/html; charset=utf-8')
      .header('content-security-policy', "default-src 'none'; script-src 'unsafe-inline' https://checkout.razorpay.com; frame-src https://api.razorpay.com https://checkout.razorpay.com; connect-src https://api.razorpay.com https://lumberjack.razorpay.com; style-src 'unsafe-inline'")
      .send(`<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Pay Demandly</title>${body}`);
  });
}
