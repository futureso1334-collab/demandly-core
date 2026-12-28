import type { FastifyInstance } from 'fastify';
import type { Ctx } from '../context.js';
import type { Queryable } from '../db.js';
import { AppError } from '../errors.js';
import { hashToken, newOtpCode, newRefreshToken, otpHash, signJwt, verifyJwt } from '../crypto.js';
import { me } from '../auth.js';

const PHONE = '^\\+[1-9][0-9]{7,14}$';
const phoneSchema = { type: 'string', pattern: PHONE } as const;

interface UserRow { id: string; phone: string; name: string; role: string; language: string; country_code: string; created_at: string }
const USER_COLS = 'id, phone, name, role, language, country_code, created_at';

/** The app decides what to show from user.status. Only brands and retailers need approval. */
export async function withStatus<T extends { id: string; role: string }>(c: Pick<Queryable, 'query'>, user: T) {
  if (user.role === 'rider') {
    const r = await c.query<{ active: boolean }>('SELECT active FROM riders WHERE user_id=$1',[user.id]);
    return { ...user, status: r.rows[0]?.active ? 'approved' : 'pending' };
  }
  if (!['brand','retailer','partner'].includes(user.role)) return { ...user, status: 'approved' };
  const table = user.role === 'brand' ? 'brands' : user.role === 'retailer' ? 'retailers' : 'partners';
  const r = await c.query<{ status: string }>(`SELECT status FROM ${table} WHERE user_id = $1`, [user.id]);
  return { ...user, status: r.rows[0]?.status ?? 'pending' };
}

export async function issueTokens(ctx: Ctx, c: Queryable, user: UserRow) {
  let claims: Record<string, unknown> = { sub: user.id, typ: 'access', role: user.role };
  if (user.role === 'brand') {
    const r = await c.query<{ id: string }>('SELECT id FROM brands WHERE user_id = $1', [user.id]);
    if (r.rows[0]) claims.brand_id = r.rows[0].id;
  } else if (user.role === 'retailer') {
    const r = await c.query<{ id: string }>('SELECT id FROM retailers WHERE user_id = $1', [user.id]);
    if (r.rows[0]) claims.retailer_id = r.rows[0].id;
  }
  const refresh = newRefreshToken();
  await c.query(`INSERT INTO sessions (user_id, token_hash, expires_at) VALUES ($1,$2, now() + make_interval(secs => $3))`,
    [user.id, hashToken(refresh), ctx.cfg.refreshTtlSec]);
  return { token: signJwt(claims, ctx.cfg.jwtSecret, ctx.cfg.accessTtlSec), refresh_token: refresh, expires_in: ctx.cfg.accessTtlSec };
}

const str = (v: unknown, name: string, min: number, max: number, optional = false): string | null => {
  if (v === undefined || v === null || v === '') { if (optional) return null; throw new AppError('BAD_REQUEST', `profile.${name} is required.`); }
  if (typeof v !== 'string' || v.trim().length < min || v.length > max) throw new AppError('BAD_REQUEST', `profile.${name} is not valid.`);
  return v.trim();
};
const num = (v: unknown, name: string, lo: number, hi: number): number | null => {
  if (v === undefined || v === null) return null;
  if (typeof v !== 'number' || !Number.isFinite(v) || v < lo || v > hi) throw new AppError('BAD_REQUEST', `profile.${name} is not valid.`);
  return v;
};

export async function authRoutes(app: FastifyInstance, ctx: Ctx) {
  app.post('/auth/otp', {
    schema: { body: { type: 'object', required: ['phone'], additionalProperties: false, properties: { phone: phoneSchema } } },
  }, async (req) => {
    const { phone } = req.body as { phone: string };
    const code = ctx.cfg.devFixedOtp ?? newOtpCode();
    await ctx.db.tx((c) => c.query('SELECT create_otp($1, $2)', [phone, otpHash(ctx.cfg.otpSecret, phone, code)]));
    await ctx.sms.send(phone, code);
    return { ok: true };
  });

  app.post('/auth/verify', {
    schema: { body: { type: 'object', required: ['phone', 'otp'], additionalProperties: false,
      properties: { phone: phoneSchema, otp: { type: 'string', pattern: '^[0-9]{6}$' } } } },
  }, async (req) => {
    const { phone, otp } = req.body as { phone: string; otp: string };
    // Verify with the SMS provider before consuming the local challenge. A provider outage must not burn a valid OTP.
    const providerOk = await ctx.sms.verify(phone, otp);
    if (!providerOk) {
      // Count provider-rejected codes in the database too, preserving the per-phone attempt cap.
      const rejectedHash = otpHash(ctx.cfg.otpSecret, phone, `provider-rejected:${otp}`);
      await ctx.db.tx(async (c) => c.query('SELECT verify_otp($1,$2)', [phone, rejectedHash]));
      throw new AppError('INVALID_OTP', 'The code is wrong or has expired.');
    }
    // Consume the local HMAC challenge only after MSG91 confirms the same OTP.
    const ok = await ctx.db.tx(async (c) => (await c.query<{ v: boolean }>('SELECT verify_otp($1,$2) AS v', [phone, otpHash(ctx.cfg.otpSecret, phone, otp)])).rows[0].v);
    if (!ok) throw new AppError('INVALID_OTP', 'The code is wrong or has expired.');
    const u = await ctx.db.query<UserRow>(`SELECT ${USER_COLS} FROM users WHERE phone = $1`, [phone]);
    if (!u.rows[0]) {
      return { token: null, user: null, signup_token: signJwt({ sub: phone, typ: 'signup' }, ctx.cfg.jwtSecret, ctx.cfg.signupTtlSec) };
    }
    const t = await ctx.db.tx((c) => issueTokens(ctx, c, u.rows[0]));
    return { ...t, user: await withStatus(ctx.db, u.rows[0]) };
  });

  app.post('/auth/refresh', {
    schema: { body: { type: 'object', required: ['refresh_token'], additionalProperties: false, properties: { refresh_token: { type: 'string', minLength: 20, maxLength: 200 } } } },
  }, async (req) => {
    const { refresh_token } = req.body as { refresh_token: string };
    const h = hashToken(refresh_token);
    const out = await ctx.db.tx(async (c) => {
      const used = await c.query<{ user_id: string }>(
        `UPDATE sessions SET revoked_at = now() WHERE token_hash = $1 AND revoked_at IS NULL AND expires_at > now() RETURNING user_id`, [h]);
      if (!used.rows[0]) return null;
      const u = await c.query<UserRow>(`SELECT ${USER_COLS} FROM users WHERE id = $1`, [used.rows[0].user_id]);
      return { ...(await issueTokens(ctx, c, u.rows[0])), user: await withStatus(c, u.rows[0]) };
    });
    if (!out) {
      // A revoked token being replayed suggests theft: end every session of that user.
      await ctx.db.query(`UPDATE sessions SET revoked_at = now() WHERE revoked_at IS NULL AND user_id IN (SELECT user_id FROM sessions WHERE token_hash = $1)`, [h]);
      throw new AppError('UNAUTHORIZED', 'Refresh token is invalid or expired.');
    }
    return out;
  });

  app.post('/auth/logout', {
    schema: { body: { type: 'object', required: ['refresh_token'], additionalProperties: false, properties: { refresh_token: { type: 'string', maxLength: 200 } } } },
  }, async (req) => {
    const { refresh_token } = req.body as { refresh_token: string };
    await ctx.db.query('UPDATE sessions SET revoked_at = now() WHERE token_hash = $1 AND revoked_at IS NULL', [hashToken(refresh_token)]);
    return { ok: true };
  });

  app.post('/auth/register', {
    schema: { body: { type: 'object', required: ['signup_token', 'name', 'role', 'language', 'profile'], additionalProperties: false,
      properties: {
        signup_token: { type: 'string', maxLength: 1000 },
        name: { type: 'string', minLength: 1, maxLength: 120 },
        role: { enum: ['brand', 'retailer', 'partner', 'rider', 'customer'] },
        language: { enum: ['te', 'hi', 'en'] },
        profile: { type: 'object' },
      } } },
  }, async (req, reply) => {
    const b = req.body as { signup_token: string; name: string; role: 'brand' | 'retailer' | 'partner' | 'rider' | 'customer'; language: string; profile: Record<string, unknown> };
    const claims = verifyJwt(b.signup_token, ctx.cfg.jwtSecret, 'signup');
    const phone = claims.sub;                       // the phone proven by OTP, never a client value
    const p = b.profile;
    const out = await ctx.db.tx(async (c) => {
      const ins = await c.query<UserRow>(
        `INSERT INTO users (phone, name, role, language) VALUES ($1,$2,$3,$4) RETURNING ${USER_COLS}`,
        [phone, b.name.trim(), b.role, b.language]);
      const user = ins.rows[0];
      let profile: Record<string, unknown> | null;
      if (b.role === 'brand') {
        const r = await c.query(
          `INSERT INTO brands (user_id, name, gstin, fssai_no) VALUES ($1,$2,$3,$4) RETURNING id, name, gstin, fssai_no, status`,
          [user.id, str(p.name, 'name', 1, 120), str(p.gstin, 'gstin', 15, 15, true), str(p.fssai_no, 'fssai_no', 14, 14, true)]);
        profile = r.rows[0];
      } else if (b.role === 'retailer') {
        const r = await c.query(
          `INSERT INTO retailers (user_id, shop_name, category, address, pincode, city, lat, lng, shop_photo_url)
           VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)
           RETURNING id, shop_name, category, address, pincode, city, lat, lng, shop_photo_url, status`,
          [user.id, str(p.shop_name, 'shop_name', 1, 120), str(p.category, 'category', 1, 60), str(p.address, 'address', 3, 300),
           (() => { const v = str(p.pincode, 'pincode', 6, 6); if (!/^[0-9]{6}$/.test(v!)) throw new AppError('BAD_REQUEST', 'profile.pincode must be 6 digits.'); return v; })(),
           str(p.city, 'city', 1, 80, true), num(p.lat, 'lat', -90, 90), num(p.lng, 'lng', -180, 180),
           str(p.shop_photo_url, 'shop_photo_url', 8, 500, true)]);
        profile = r.rows[0];
      } else if (b.role === 'partner') {
        const r = await c.query(
          `INSERT INTO partners(user_id,name) VALUES($1,$2) RETURNING user_id,name,status`,
          [user.id, str(p.name, 'name', 1, 120)],
        );
        profile = r.rows[0];
      } else if (b.role === 'rider') {
        const r = await c.query(
          `INSERT INTO riders(user_id,active) VALUES($1,false) RETURNING user_id,hub_id,active`, [user.id],
        );
        profile = r.rows[0];
      } else {
        profile = null;
      }
      return { user, profile, tokens: await issueTokens(ctx, c, user) };
    }).catch((e) => {
      if ((e as { code?: string }).code === '23505') throw new AppError('BAD_REQUEST', 'This phone number is already registered. Log in instead.', 409);
      throw e;
    });
    return reply.code(201).send({ ...out.tokens, user: { ...out.user, status: (out.profile as { status?: string } | null)?.status ?? (b.role === 'rider' ? 'pending' : 'approved') }, profile: out.profile });
  });
}

export { me };
