import type { FastifyInstance } from 'fastify';
import type { Ctx } from '../context.js';
import { AppError } from '../errors.js';
import { me } from '../auth.js';
import { audit } from '../audit.js';
import { decodeCursor, encodeCursor, listQuery } from '../util.js';

export async function disputeRoutes(app: FastifyInstance, ctx: Ctx) {
  app.post('/disputes', {
    preHandler: ctx.auth.requireRole('retailer'),
    schema: { body: { type: 'object', required: ['reason'], additionalProperties: false, properties: {
      qr_code: { type: 'string', pattern: '^[A-Za-z0-9_-]{4,64}$' },
      reason: { type: 'string', minLength: 3, maxLength: 1000 },
      photo_url: { type: 'string', maxLength: 500, pattern: '^https://' },
    } } },
  }, async (req, reply) => {
    const b = req.body as { qr_code?: string; reason: string; photo_url?: string };
    const rid = me(req).retailerId!;
    let unitId: string | null = null;
    if (b.qr_code) {
      // A dispute may only reference a unit that is (or was) tied to this shop.
      const u = await ctx.db.query<{ id: string }>(
        `SELECT u.id FROM units u WHERE u.qr_code = $1 AND (u.retailer_id = $2 OR EXISTS (SELECT 1 FROM stock_movements m WHERE m.unit_id = u.id AND m.retailer_id = $2))`, [b.qr_code, rid]);
      if (!u.rows[0]) throw new AppError('UNKNOWN_QR', 'This QR code is not recognised.');
      unitId = u.rows[0].id;
    }
    const r = await ctx.db.query(
      `INSERT INTO disputes (retailer_id, unit_id, reason, photo_url) VALUES ($1,$2,$3,$4) RETURNING id, retailer_id, unit_id, reason, photo_url, status, created_at`,
      [rid, unitId, b.reason.trim(), b.photo_url ?? null]);
    return reply.code(201).send({ ...r.rows[0], qr_code: b.qr_code ?? null });
  });

  app.get('/disputes', { preHandler: ctx.auth.requireRole('retailer', 'admin'), schema: { querystring: listQuery } }, async (req) => {
    const p = me(req);
    const q = req.query as { cursor?: string; limit: number };
    const cur = decodeCursor<{ t: string; id: string }>(q.cursor);
    const r = await ctx.db.query(
      `SELECT d.id, d.retailer_id, d.unit_id, u.qr_code, d.reason, d.photo_url, d.status, d.created_at
         FROM disputes d LEFT JOIN units u ON u.id = d.unit_id
        WHERE ($1::uuid IS NULL OR d.retailer_id = $1) AND ($2::timestamptz IS NULL OR (d.created_at, d.id) < ($2, $3::uuid))
        ORDER BY d.created_at DESC, d.id DESC LIMIT $4`, [p.role === 'retailer' ? p.retailerId : null, cur?.t ?? null, cur?.id ?? null, q.limit + 1]);
    const items = r.rows.slice(0, q.limit) as { created_at: string; id: string }[];
    return { items, next_cursor: r.rows.length > q.limit ? encodeCursor({ t: items[items.length - 1].created_at, id: items[items.length - 1].id }) : null };
  });

  app.patch('/admin/disputes/:id', {
    preHandler: ctx.auth.requireRole('admin'),
    schema: { params: { type: 'object', required: ['id'], properties: { id: { type: 'string', format: 'uuid' } } },
      body: { type: 'object', required: ['status'], additionalProperties: false, properties: { status: { enum: ['resolved', 'rejected'] } } } },
  }, async (req) => {
    const { id } = req.params as { id: string };
    const { status } = req.body as { status: string };
    return ctx.db.tx(async (c) => {
      const r = await c.query(`UPDATE disputes SET status = $2 WHERE id = $1 AND status = 'open' RETURNING id, retailer_id, unit_id, reason, photo_url, status, created_at`, [id, status]);
      if (!r.rows[0]) {
        const ex = await c.query('SELECT 1 FROM disputes WHERE id = $1', [id]);
        throw ex.rows[0] ? new AppError('NOT_ALLOWED', 'This dispute is already closed.', 409) : new AppError('NOT_FOUND', 'Not found.');
      }
      await audit(c, me(req).userId, 'dispute.decide', 'disputes', id, { status });
      return r.rows[0];
    });
  });
}
