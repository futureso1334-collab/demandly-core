import type { FastifyInstance } from 'fastify';
import type { Ctx } from '../context.js';
import { AppError } from '../errors.js';
import { me } from '../auth.js';
import { decodeCursor, encodeCursor, listQuery, requestId } from '../util.js';

const PRODUCT_COLS = `p.id, p.brand_id, p.sku, p.name, p.image_url, p.mrp_paise, p.retailer_margin_bps, p.platform_fee_bps, p.delivery_fee_paise,
  p.currency_code, p.tax_code, p.shelf_life_days, p.min_remaining_days, p.moq, p.is_trial_pack, p.warranty_days, p.disposal_info, p.active`;

export async function catalogRoutes(app: FastifyInstance, ctx: Ctx) {
  app.get('/products', {
    preHandler: ctx.auth.requireRole('brand', 'admin'),
    schema: { querystring: { ...listQuery, properties: { ...listQuery.properties, brand_id: { type: 'string', format: 'uuid' } } } },
  }, async (req) => {
    const p = me(req);
    const q = req.query as { cursor?: string; limit: number; brand_id?: string };
    const after = decodeCursor<{ id: string }>(q.cursor)?.id ?? null;
    // Brands only ever see their own products: brand_id comes from the token.
    const brandId = p.role === 'brand' ? p.brandId! : q.brand_id ?? null;
    const r = await ctx.db.query(
      `SELECT ${PRODUCT_COLS} FROM products p
        WHERE ($1::uuid IS NULL OR p.brand_id = $1) AND ($2::uuid IS NULL OR p.id > $2)
        ORDER BY p.id LIMIT $3`, [brandId, after, q.limit + 1]);
    const items = r.rows.slice(0, q.limit);
    return { items, next_cursor: r.rows.length > q.limit ? encodeCursor({ id: items[items.length - 1].id }) : null };
  });

  app.post('/products', {
    preHandler: ctx.auth.requireRole('brand'),
    schema: { body: { type: 'object', required: ['sku', 'name', 'mrp_paise', 'retailer_margin_bps', 'platform_fee_bps'], additionalProperties: false, properties: {
      sku: { type: 'string', minLength: 1, maxLength: 64 },
      name: { type: 'string', minLength: 1, maxLength: 200 },
      image_url: { type: 'string', maxLength: 500, pattern: '^https?://' },
      mrp_paise: { type: 'integer', minimum: 1, maximum: 100_000_000 },
      retailer_margin_bps: { type: 'integer', minimum: 0, maximum: 10000 },
      platform_fee_bps: { type: 'integer', minimum: 0, maximum: 10000 },
      delivery_fee_paise: { type: 'integer', minimum: 0, maximum: 10_000_000, default: 0 },
      tax_code: { type: 'string', maxLength: 20 },
      shelf_life_days: { type: 'integer', minimum: 1, maximum: 36500 },
      min_remaining_days: { type: 'integer', minimum: 0, maximum: 36500, default: 0 },
      moq: { type: 'integer', minimum: 1, maximum: 1_000_000, default: 1 },
      is_trial_pack: { type: 'boolean', default: false },
      warranty_days: { type: 'integer', minimum: 0, maximum: 36500 },
      disposal_info: { type: 'string', maxLength: 1000 },
    } } },
  }, async (req, reply) => {
    const b = req.body as Record<string, any>;
    if (b.retailer_margin_bps + b.platform_fee_bps > 10000) throw new AppError('BAD_REQUEST', 'Margin plus platform fee cannot exceed 100%.');
    const r = await ctx.db.query(
      `INSERT INTO products AS p (brand_id, sku, name, image_url, mrp_paise, retailer_margin_bps, platform_fee_bps, delivery_fee_paise,
         tax_code, shelf_life_days, min_remaining_days, moq, is_trial_pack, warranty_days, disposal_info)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15) RETURNING ${PRODUCT_COLS}`,
      [me(req).brandId, b.sku.trim(), b.name.trim(), b.image_url ?? null, b.mrp_paise, b.retailer_margin_bps, b.platform_fee_bps,
       b.delivery_fee_paise, b.tax_code ?? null, b.shelf_life_days ?? null, b.min_remaining_days, b.moq, b.is_trial_pack,
       b.warranty_days ?? null, b.disposal_info ?? null]);
    return reply.code(201).send(r.rows[0]);
  });

  app.post('/products/:id/batches', {
    preHandler: ctx.auth.requireRole('brand'),
    schema: {
      params: { type: 'object', required: ['id'], properties: { id: { type: 'string', format: 'uuid' } } },
      body: { type: 'object', required: ['batch_no', 'mfg_date', 'quantity'], additionalProperties: false, properties: {
        batch_no: { type: 'string', minLength: 1, maxLength: 64 },
        mfg_date: { type: 'string', format: 'date' },
        expiry_date: { type: 'string', format: 'date' },
        quantity: { type: 'integer', minimum: 1, maximum: 10000 },
      } },
    },
  }, async (req, reply) => {
    const reqId = requestId(req.headers);
    const { id } = req.params as { id: string };
    const b = req.body as { batch_no: string; mfg_date: string; expiry_date?: string; quantity: number };
    if (b.expiry_date && b.expiry_date <= b.mfg_date) throw new AppError('BAD_REQUEST', 'expiry_date must be after mfg_date.');
    const out = await ctx.db.tx(async (c) => {
      // brand_id is taken from the token; the function rejects a product of another brand with NOT_ALLOWED.
      const r = await c.query<{ r: { batch_id: string; qr_codes: string[] } }>(
        'SELECT create_batch($1,$2,$3,$4,$5,$6,$7) AS r', [reqId, me(req).brandId, id, b.batch_no.trim(), b.mfg_date, b.expiry_date ?? null, b.quantity]);
      const batch = await c.query(`SELECT id, product_id, batch_no, mfg_date, expiry_date FROM batches WHERE id = $1`, [r.rows[0].r.batch_id]);
      return { batch: { ...batch.rows[0], quantity: r.rows[0].r.qr_codes.length }, qr_codes: r.rows[0].r.qr_codes };
    });
    return reply.code(201).send(out);
  });
}
