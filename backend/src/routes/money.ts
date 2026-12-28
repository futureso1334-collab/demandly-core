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
    preHandler: ctx.auth.requireRole('retailer','brand'),
    schema: { body: { type: 'object', required: ['amount_paise'], additionalProperties: false, properties: { amount_paise: { type: 'integer', minimum: 1, maximum: 100_000_000_00 } } } },
  }, async (req, reply) => {
    const reqId = requestId(req.headers);
    const principal = me(req);
    const party = principal.role;
    const partyId = party === 'brand' ? principal.brandId! : principal.retailerId!;
    const { amount_paise } = req.body as { amount_paise: number };

    // create_settlement serializes the tenant wallet, checks the available balance,
    // and persists the request idempotently for both brands and retailers.
    const sid = await ctx.db.tx(async (c) => {
      const r = await c.query<{ r: { settlement_id: string } }>(
        'SELECT create_settlement($1,$2::party_type,$3,$4,$5) AS r',
        [reqId, party, partyId, amount_paise, cur],
      );
      return r.rows[0].r.settlement_id;
    });

    const row = await ctx.db.query<{ status: string; gateway_ref: string | null; amount_paise: number }>(
      'SELECT status,gateway_ref,amount_paise FROM settlements WHERE id=$1', [sid],
    );
    let ref = row.rows[0].gateway_ref;
    if (!ref && row.rows[0].status === 'pending') {
      const order = await ctx.gateway.createOrder({
        amount_paise: row.rows[0].amount_paise, currency: cur, receipt: sid,
      });
      const upd = await ctx.db.query<{ gateway_ref: string }>(
        'UPDATE settlements SET gateway_ref=$2 WHERE id=$1 AND gateway_ref IS NULL RETURNING gateway_ref',
        [sid, order.order_id],
      );
      ref = upd.rows[0]?.gateway_ref ??
        (await ctx.db.query<{ gateway_ref: string }>('SELECT gateway_ref FROM settlements WHERE id=$1', [sid])).rows[0].gateway_ref;
    }
    const settlement = (await ctx.db.query(
      `SELECT ${SETTLEMENT_COLS} FROM settlements WHERE id=$1`, [sid],
    )).rows[0];
    return reply.code(201).send({
      settlement,
      payment_url: settlement.status === 'pending' ? ctx.gateway.paymentUrl(sid) : null,
      mode: ctx.cfg.razorpayMode,
    });
  });
}

/** Hosted checkout page for a pending settlement or customer order payment. */
export async function payPageRoute(app: FastifyInstance, ctx: Ctx) {
  app.get('/pay/:id', { schema: { params: { type: 'object', required: ['id'], properties: { id: { type: 'string', format: 'uuid' } } } } }, async (req, reply) => {
    const id = (req.params as { id: string }).id;
    const settlement = await ctx.db.query<{ amount_paise: number; gateway_ref: string | null; status: string; currency_code: string }>(
      `SELECT amount_paise,gateway_ref,status,currency_code FROM settlements WHERE id=$1`, [id],
    );
    let payment = settlement.rows[0] ?? null;
    if (!payment) {
      const order = await ctx.db.query<{ amount_paise: number; provider_order_id: string | null; status: string; currency_code: string }>(
        `SELECT p.amount_paise,p.provider_order_id,p.status,p.currency_code
           FROM order_payments p JOIN orders o ON o.id=p.order_id
          WHERE p.id=$1 AND p.provider='razorpay'`, [id],
      );
      const row = order.rows[0];
      if (row) payment = {
        amount_paise: row.amount_paise,
        gateway_ref: row.provider_order_id,
        status: row.status,
        currency_code: row.currency_code,
      };
    }
    if (!payment || !payment.gateway_ref || payment.status !== 'pending') {
      throw new AppError('NOT_FOUND', 'No payment is waiting here.');
    }
    const mock = ctx.cfg.razorpayMode === 'mock';
    const body = mock
      ? `<p>Mock payment mode. Order <code>${esc(payment.gateway_ref)}</code> for ${(payment.amount_paise / 100).toFixed(2)} ${esc(payment.currency_code)}.</p><p>Return to the Demandly app to simulate a successful or failed mock payment.</p>`
      : `<script src="https://checkout.razorpay.com/v1/checkout.js"></script>
         <script>
           const options = {
             key: ${JSON.stringify(ctx.gateway.checkoutKeyId())},
             order_id: ${JSON.stringify(payment.gateway_ref)},
             amount: ${payment.amount_paise},
             currency: ${JSON.stringify(payment.currency_code)},
             name: "Demandly",
             description: "Secure marketplace payment",
             handler: function () {
               document.body.innerHTML = '<main><h2>Payment submitted</h2><p>Return to Demandly to refresh your order status.</p></main>';
             }
           };
           new Razorpay(options).open();
         </script>`;
    return reply.header('content-type', 'text/html; charset=utf-8')
      .header('content-security-policy', "default-src 'none'; script-src 'unsafe-inline' https://checkout.razorpay.com; frame-src https://api.razorpay.com https://checkout.razorpay.com; connect-src https://api.razorpay.com https://lumberjack.razorpay.com; style-src 'unsafe-inline'")
      .send(`<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Pay Demandly</title>${body}`);
  });
}
