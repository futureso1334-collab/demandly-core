import type { FastifyInstance } from 'fastify';
import type { Ctx } from '../context.js';
import { AppError } from '../errors.js';
import { me } from '../auth.js';
import { canonicalQrs, decodeCursor, encodeCursor, listQuery, requestId } from '../util.js';

const qrItem = { type: 'string', pattern: '^[A-Za-z0-9_-]{4,64}$' } as const;

export async function stockRoutes(app: FastifyInstance, ctx: Ctx) {
  app.post('/stock/receive', {
    preHandler: ctx.auth.requireRole('retailer'),
    schema: { body: { type: 'object', required: ['qr_codes'], additionalProperties: false, properties: {
      qr_codes: { type: 'array', minItems: 1, maxItems: 5000, items: qrItem } } } },
  }, async (req) => {
    const reqId = requestId(req.headers);
    const p = me(req);
    const qrs = canonicalQrs((req.body as { qr_codes: string[] }).qr_codes);
    // retailer_id comes from the token, so a shop can only receive units dispatched to itself.
    return ctx.db.tx(async (c) =>
      (await c.query<{ r: unknown }>('SELECT receive_units($1,$2,$3,$4) AS r', [reqId, p.retailerId, qrs, p.userId])).rows[0].r);
  });

  app.get('/stock', { preHandler: ctx.auth.requireRole('retailer'), schema: { querystring: listQuery } }, async (req) => {
    const q = req.query as { cursor?: string; limit: number };
    const after = decodeCursor<{ id: string }>(q.cursor)?.id ?? null;
    const r = await ctx.db.query(
      `SELECT p.id AS product_id, p.sku, p.name, p.image_url, p.mrp_paise, br.name AS brand_name,
              count(*)::int AS units_left, min(u.received_at) AS oldest_received_at, min(b.expiry_date) AS expiry_date
         FROM units u JOIN batches b ON b.id = u.batch_id JOIN products p ON p.id = b.product_id JOIN brands br ON br.id = p.brand_id
        WHERE u.retailer_id = $1 AND u.status = 'at_retailer' AND ($2::uuid IS NULL OR p.id > $2)
        GROUP BY p.id, br.name ORDER BY p.id LIMIT $3`, [me(req).retailerId, after, q.limit + 1]);
    const rows = r.rows.slice(0, q.limit);
    const items = rows.map((x: any) => ({
      product: { id: x.product_id, sku: x.sku, name: x.name, image_url: x.image_url, mrp_paise: x.mrp_paise, brand_name: x.brand_name },
      units_left: x.units_left, oldest_received_at: x.oldest_received_at, expiry_date: x.expiry_date,
    }));
    return { items, next_cursor: r.rows.length > q.limit ? encodeCursor({ id: rows[rows.length - 1].product_id }) : null };
  });

  app.get('/units/:qr', {
    preHandler: ctx.auth.requireRole('retailer', 'admin'),
    schema: { params: { type: 'object', required: ['qr'], properties: { qr: qrItem } } },
  }, async (req) => {
    const p = me(req);
    const { qr } = req.params as { qr: string };
    // A shop only sees units dispatched to it. Anything else looks like an unknown code.
    const r = await ctx.db.query(
      `SELECT u.qr_code, u.status, u.received_at, b.batch_no, b.expiry_date, p.id AS product_id, p.sku, p.name, p.image_url, p.mrp_paise
         FROM units u JOIN batches b ON b.id = u.batch_id JOIN products p ON p.id = b.product_id
        WHERE u.qr_code = $1 AND ($2::uuid IS NULL OR u.retailer_id = $2)`, [qr, p.role === 'retailer' ? p.retailerId : null]);
    const x = r.rows[0] as any;
    if (!x) throw new AppError('UNKNOWN_QR', 'This QR code is not recognised.');
    return {
      qr_code: x.qr_code, status: x.status, expiry_date: x.expiry_date, batch_no: x.batch_no, received_at: x.received_at,
      product: { id: x.product_id, sku: x.sku, name: x.name, image_url: x.image_url, mrp_paise: x.mrp_paise },
    };
  });

  app.get('/units/:qr/history', {
    preHandler: ctx.auth.requireRole('retailer'),
    schema: { params: { type: 'object', required: ['qr'], properties: { qr: qrItem } }, querystring: listQuery },
  }, async (req) => {
    const p=me(req), {qr}=req.params as {qr:string}, q=req.query as {cursor?:string;limit:number};
    const cur=decodeCursor<{t:string;id:number}>(q.cursor);
    const owned=await ctx.db.query(`SELECT 1 FROM units u WHERE u.qr_code=$1 AND
      (u.retailer_id=$2 OR EXISTS(SELECT 1 FROM stock_movements sm WHERE sm.unit_id=u.id AND sm.retailer_id=$2))`,[qr,p.retailerId]);
    if(!owned.rows[0])throw new AppError('UNKNOWN_QR','This QR code is not recognised.');
    const rows=await ctx.db.query(`SELECT sm.id,sm.status,sm.retailer_id,sm.created_at
      FROM stock_movements sm JOIN units u ON u.id=sm.unit_id
      WHERE u.qr_code=$1 AND sm.retailer_id=$2
        AND ($3::timestamptz IS NULL OR (sm.created_at,sm.id)<($3,$4::bigint))
      ORDER BY sm.created_at DESC,sm.id DESC LIMIT $5`,[qr,p.retailerId,cur?.t??null,cur?.id??null,q.limit+1]);
    const items=rows.rows.slice(0,q.limit),last=items[items.length-1] as any;
    return {qr_code:qr,items,next_cursor:rows.rows.length>q.limit?encodeCursor({t:last.created_at,id:last.id}):null};
  });

}
