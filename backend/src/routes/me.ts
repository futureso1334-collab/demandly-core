import type { FastifyInstance } from 'fastify';
import type { Ctx } from '../context.js';
import { AppError } from '../errors.js';
import { me } from '../auth.js';

export async function meRoutes(app: FastifyInstance, ctx: Ctx) {
  app.get('/me', { preHandler: ctx.auth.authenticate }, async (req) => {
    const p = me(req);
    const u = await ctx.db.query(`SELECT id, phone, email, name, role, language, country_code, created_at FROM users WHERE id = $1`, [p.userId]);
    if (!u.rows[0]) throw new AppError('UNAUTHORIZED', 'User no longer exists.');
    let profile: unknown = null;
    if (p.role === 'brand') {
      profile = (await ctx.db.query(`SELECT id, name, gstin, fssai_no, status, story, is_local, country_code FROM brands WHERE user_id = $1`, [p.userId])).rows[0] ?? null;
    } else if (p.role === 'retailer') {
      profile = (await ctx.db.query(
        `SELECT id, shop_name, category, address, pincode, city, lat, lng, shop_photo_url, status, hub_id, country_code FROM retailers WHERE user_id = $1`, [p.userId])).rows[0] ?? null;
    }
    const status = p.role === 'brand' || p.role === 'retailer' ? ((profile as { status?: string } | null)?.status ?? 'pending') : 'approved';
    return { user: { ...u.rows[0], status }, profile };
  });
}
