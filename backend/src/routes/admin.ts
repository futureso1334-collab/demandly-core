import type { FastifyInstance } from 'fastify';
import type { Ctx } from '../context.js';
import { AppError } from '../errors.js';
import { me } from '../auth.js';
import { audit } from '../audit.js';
import { canonicalQrs, requestId } from '../util.js';

const idParams = { type: 'object', required: ['id'], properties: { id: { type: 'string', format: 'uuid' } } } as const;

export async function adminRoutes(app: FastifyInstance, ctx: Ctx) {
  const admin = ctx.auth.requireRole('admin');

  app.get('/admin/riders', { preHandler: admin }, async () => {
    const r = await ctx.db.query(
      `SELECT rd.user_id,u.name,rd.hub_id,rd.active
         FROM riders rd JOIN users u ON u.id=rd.user_id
        WHERE u.status='active' ORDER BY rd.active DESC,u.name LIMIT 200`,
    );
    return { items:r.rows };
  });

  app.patch('/admin/riders/:id', {
    preHandler: admin,
    schema: { params: idParams, body: { type: 'object', required: ['active'], additionalProperties: false,
      properties: { active: { type: 'boolean' } } } },
  }, async (req) => {
    const riderId = (req.params as { id: string }).id;
    const active = (req.body as { active: boolean }).active;
    return ctx.db.tx(async (c) => {
      const old = await c.query<{ active: boolean }>('SELECT active FROM riders WHERE user_id=$1 FOR UPDATE',[riderId]);
      if (!old.rows[0]) throw new AppError('NOT_FOUND','Rider not found.');
      const updated = await c.query(
        'UPDATE riders SET active=$2 WHERE user_id=$1 RETURNING user_id,hub_id,active',
        [riderId,active],
      );
      await audit(c,me(req).userId,'rider.active','riders',riderId,{from:old.rows[0].active,to:active});
      return updated.rows[0];
    });
  });

  app.get('/admin/approvals', {
    preHandler: admin,
    schema: { querystring: { type: 'object', additionalProperties: false, properties: { status: { enum: ['pending', 'approved', 'suspended'], default: 'pending' } } } },
  }, async (req) => {
    const { status } = req.query as { status: string };
    const [brands, retailers, partners] = await Promise.all([
      ctx.db.query(`SELECT b.id, b.name, b.gstin, b.fssai_no, b.status, b.created_at, u.id AS user_id, u.name AS owner_name, u.phone
                      FROM brands b JOIN users u ON u.id = b.user_id WHERE b.status = $1 ORDER BY b.created_at, b.id LIMIT 200`, [status]),
      ctx.db.query(`SELECT r.id, r.shop_name, r.category, r.address, r.pincode, r.city, r.lat, r.lng, r.shop_photo_url, r.status, r.created_at,
                           u.id AS user_id, u.name AS owner_name, u.phone
                      FROM retailers r JOIN users u ON u.id = r.user_id WHERE r.status = $1 ORDER BY r.created_at, r.id LIMIT 200`, [status]),
      ctx.db.query(`SELECT p.user_id AS id,p.name,p.commission_bps,p.status,p.created_at,u.name AS owner_name,u.phone
                      FROM partners p JOIN users u ON u.id=p.user_id WHERE p.status=$1 ORDER BY p.user_id LIMIT 200`, [status]),
    ]);
    return { brands: brands.rows, retailers: retailers.rows, partners: partners.rows };
  });

  for (const [path, table, cols] of [
    ['brands', 'brands', 'id, name, gstin, fssai_no, status'],
    ['retailers', 'retailers', 'id, shop_name, category, pincode, status'],
  ] as const) {
    app.patch(`/admin/${path}/:id`, {
      preHandler: admin,
      schema: { params: idParams, body: { type: 'object', required: ['status'], additionalProperties: false, properties: { status: { enum: ['pending', 'approved', 'suspended'] } } } },
    }, async (req) => {
      const { id } = req.params as { id: string };
      const { status } = req.body as { status: string };
      return ctx.db.tx(async (c) => {
        const old = await c.query<{ status: string }>(`SELECT status FROM ${table} WHERE id = $1 FOR UPDATE`, [id]);
        if (!old.rows[0]) throw new AppError('NOT_FOUND', 'Not found.');
        const r = await c.query(`UPDATE ${table} SET status = $2 WHERE id = $1 RETURNING ${cols}`, [id, status]);
        await audit(c, me(req).userId, `${table.slice(0, -1)}.status`, table, id, { from: old.rows[0].status, to: status });
        return r.rows[0];
      });
    });
  }


  app.patch('/admin/partners/:id', {
    preHandler: admin,
    schema: { params: idParams, body: { type: 'object', required: ['status'], additionalProperties: false,
      properties: { status: { enum: ['pending','approved','suspended'] } } } },
  }, async (req) => {
    const partnerId = (req.params as { id: string }).id;
    const status = (req.body as { status: string }).status;
    return ctx.db.tx(async (c) => {
      const old = await c.query<{ status: string }>('SELECT status FROM partners WHERE user_id=$1 FOR UPDATE',[partnerId]);
      if (!old.rows[0]) throw new AppError('NOT_FOUND','Partner not found.');
      const updated = await c.query(
        'UPDATE partners SET status=$2 WHERE user_id=$1 RETURNING user_id,name,commission_bps,status',
        [partnerId,status],
      );
      await audit(c,me(req).userId,'partner.status','partners',partnerId,{from:old.rows[0].status,to:status});
      return updated.rows[0];
    });
  });

  app.post('/admin/retailers/:id/partner', {
    preHandler: admin,
    schema: { params: idParams, body: { type: 'object', required: ['partner_user_id'], additionalProperties: false,
      properties: { partner_user_id: { type: 'string', format: 'uuid' } } } },
  }, async (req) => {
    const retailerId = (req.params as { id: string }).id;
    const partnerId = (req.body as { partner_user_id: string }).partner_user_id;
    return ctx.db.tx(async (c) => {
      const retailer = await c.query<{ id: string }>(`SELECT id FROM retailers WHERE id=$1 AND status='approved' FOR UPDATE`, [retailerId]);
      const partner = await c.query<{ user_id: string }>(`SELECT user_id FROM partners WHERE user_id=$1 AND status='approved' FOR UPDATE`, [partnerId]);
      if (!retailer.rows[0] || !partner.rows[0]) throw new AppError('NOT_FOUND', 'Approved retailer or partner not found.');
      await c.query(
        `INSERT INTO partner_retailers(retailer_id,partner_user_id,onboarded) VALUES($1,$2,true)
         ON CONFLICT(retailer_id) DO UPDATE SET partner_user_id=excluded.partner_user_id,onboarded=true`,
        [retailerId,partnerId],
      );
      await audit(c,me(req).userId,'partner.retailer.assigned','retailers',retailerId,{partner_user_id:partnerId});
      return { retailer_id:retailerId,partner_user_id:partnerId,onboarded:true };
    });
  });

  app.patch('/admin/partners/:id/commission', {
    preHandler: admin,
    schema: { params: idParams, body: { type: 'object', required: ['commission_bps'], additionalProperties: false,
      properties: { commission_bps: { type: 'integer', minimum: 0, maximum: 10000 } } } },
  }, async (req) => {
    const partnerId = (req.params as { id: string }).id;
    const commission = (req.body as { commission_bps: number }).commission_bps;
    const r = await ctx.db.query(
      `UPDATE partners SET commission_bps=$2 WHERE user_id=$1 RETURNING user_id,name,commission_bps,status`,
      [partnerId,commission],
    );
    if (!r.rows[0]) throw new AppError('NOT_FOUND','Partner not found.');
    await audit(ctx.db,me(req).userId,'partner.commission.updated','partners',partnerId,{commission_bps:commission});
    return r.rows[0];
  });

  app.post('/admin/dispatch', {
    preHandler: admin,
    schema: { body: { type: 'object', required: ['retailer_id', 'qr_codes'], additionalProperties: false, properties: {
      retailer_id: { type: 'string', format: 'uuid' },
      qr_codes: { type: 'array', minItems: 1, maxItems: 5000, items: { type: 'string', pattern: '^[A-Za-z0-9_-]{4,64}$' } } } } },
  }, async (req) => {
    const reqId = requestId(req.headers);
    const b = req.body as { retailer_id: string; qr_codes: string[] };
    const qrs = canonicalQrs(b.qr_codes);
    const actor = me(req).userId;
    return ctx.db.tx(async (c) => {
      const ex = await c.query<{ status: string }>('SELECT status FROM retailers WHERE id = $1', [b.retailer_id]);
      if (!ex.rows[0]) throw new AppError('NOT_FOUND', 'Retailer not found.');
      const r = await c.query<{ r: Record<string, unknown> }>('SELECT dispatch_units($1,$2,$3,$4) AS r', [reqId, b.retailer_id, qrs, actor]);
      await audit(c, actor, 'stock.dispatch', 'retailers', b.retailer_id, { request_id: reqId, units: qrs.length });
      return r.rows[0].r;
    });
  });
}
