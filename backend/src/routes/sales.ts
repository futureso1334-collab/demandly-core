import type { FastifyInstance } from 'fastify';
import type { Ctx } from '../context.js';
import { AppError } from '../errors.js';
import { me } from '../auth.js';
import { checkSoldAt } from '../util.js';
import { publishEvent } from '../outbox.js';

export async function salesRoutes(app: FastifyInstance, ctx: Ctx) {
  app.post('/sales', {
    preHandler: ctx.auth.requireRole('retailer'),
    schema: { body: { type: 'object', required: ['qr_code', 'client_sale_id', 'price_paise', 'sold_at'], additionalProperties: false, properties: {
      qr_code: { type: 'string', pattern: '^[A-Za-z0-9_-]{4,64}$' },
      client_sale_id: { type: 'string', format: 'uuid' },
      price_paise: { type: 'integer', minimum: 1, maximum: 100_000_000 },
      sold_at: { type: 'string', format: 'date-time' },
    } } },
  }, async (req, reply) => {
    const p = me(req);
    const b = req.body as { qr_code: string; client_sale_id: string; price_paise: number; sold_at: string };
    const soldAt = checkSoldAt(b.sold_at, Date.now(), ctx.cfg.soldAtMaxFutureSec, ctx.cfg.soldAtMaxAgeDays);
    try {
      // Always through the database function; retailer_id is from the token. A retry with the same client_sale_id returns the same sale.
      const r = await ctx.db.tx((c) => c.query(
        'SELECT * FROM record_sale($1,$2,$3,$4,$5)', [b.qr_code, p.retailerId, b.client_sale_id.toLowerCase(), b.price_paise, soldAt]));
      const s = r.rows[0] as any;
      void ctx.db.query<{ mrp_paise: number; brand_id: string }>(
        `SELECT p.mrp_paise,p.brand_id FROM units u JOIN batches b ON b.id=u.batch_id JOIN products p ON p.id=b.product_id WHERE u.id=$1`, [s.unit_id])
        .then((m) => { void ctx.fraud.afterSale(p.retailerId!, s.unit_id, s.price_paise, m.rows[0]?.mrp_paise ?? s.price_paise); if (m.rows[0]?.brand_id) void publishEvent(ctx.db, m.rows[0].brand_id, 'sale.created', b.client_sale_id, { sale_id: s.id, unit_id: s.unit_id, price_paise: s.price_paise, sold_at: soldAt }); })
        .catch(() => {});
      return reply.code(201).send({ ...s, qr_code: b.qr_code });
    } catch (e) {
      const code = (e as { message?: string }).message;
      if (code === 'UNKNOWN_QR' || code === 'NOT_IN_YOUR_STOCK') await ctx.fraud.scanFailed(p.retailerId!);
      throw e;
    }
  });

  // Convenience for the app: did this client_sale_id already land? (Offline queues check before resending.)
  app.get('/sales/:client_sale_id', {
    preHandler: ctx.auth.requireRole('retailer'),
    schema: { params: { type: 'object', required: ['client_sale_id'], properties: { client_sale_id: { type: 'string', format: 'uuid' } } } },
  }, async (req) => {
    const r = await ctx.db.query(
      `SELECT s.*, u.qr_code FROM sales s JOIN units u ON u.id = s.unit_id WHERE s.retailer_id = $1 AND s.client_sale_id = $2`,
      [me(req).retailerId, (req.params as { client_sale_id: string }).client_sale_id.toLowerCase()]);
    if (!r.rows[0]) throw new AppError('NOT_FOUND', 'No such sale.');
    return r.rows[0];
  });
}
