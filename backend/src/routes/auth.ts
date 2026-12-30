import type { FastifyInstance } from 'fastify';
import type { Ctx } from '../context.js';
import type { Queryable } from '../db.js';
import { AppError } from '../errors.js';
import { createHash } from 'node:crypto';
import { hashToken, newOtpCode, newRefreshToken, otpHash, signJwt, verifyJwt } from '../crypto.js';
import { me } from '../auth.js';

const PHONE = '^\\+[1-9][0-9]{7,14}$';
const phoneSchema = { type: 'string', pattern: PHONE } as const;

interface UserRow { id: string; phone: string | null; email: string | null; name: string; role: string; language: string; country_code: string; created_at: string }
const USER_COLS = 'id, phone, email, name, role, language, country_code, created_at';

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
function setSessionCookies(reply: any, ctx: Ctx, tokens: { token: string; refresh_token: string; expires_in: number }) {
  const sameSite = ctx.cfg.nodeEnv === 'production' ? 'None; Secure' : 'Lax';
  const access = `demandly_access=${encodeURIComponent(tokens.token)}; HttpOnly; SameSite=${sameSite}; Path=/api/v1; Max-Age=${tokens.expires_in}`;
  const refresh = `demandly_refresh=${encodeURIComponent(tokens.refresh_token)}; HttpOnly; SameSite=${sameSite}; Path=/api/v1/auth; Max-Age=${ctx.cfg.refreshTtlSec}`;
  reply.header('set-cookie', [access, refresh]);
}

function readRefreshCookie(req: any): string | null {
  const raw = req.headers.cookie ?? '';
  const item = raw.split(';').map((part: string) => part.trim()).find((part: string) => part.startsWith('demandly_refresh='));
  return item ? decodeURIComponent(item.slice('demandly_refresh='.length)) : null;
}


  const authConfigured = () => {
    if (ctx.cfg.jwtSecret.length < 32 || ctx.cfg.otpSecret.length < 32) {
      throw new AppError('NOT_CONFIGURED', 'Authentication is not configured yet.', 503);
    }
  };

  app.post('/auth/email/otp', {
    schema: { body: { type: 'object', required: ['email'], additionalProperties: false,
      properties: { email: { type: 'string', format: 'email', maxLength: 254 } } } },
  }, async (req) => {
    authConfigured();
    if (!ctx.emailOtp && !ctx.cfg.otpDevMode) {
      throw new AppError('NOT_CONFIGURED', 'Email OTP is not configured yet.', 503);
    }
    const email = (req.body as { email: string }).email.trim().toLowerCase();
    const ip = req.ip ?? 'unknown';
    const keys = [
      { value: email, limit: 5 },
      { value: ip, limit: 20 },
    ].map(item => ({ key: createHash('sha256').update(item.value).digest('hex'), limit: item.limit }));
    const allowed = await ctx.db.tx(async (db) => {
      for (const item of keys) {
        const r = await db.query<{ request_count: number }>(
          `INSERT INTO email_otp_rate_limits(key_hash,window_started_at,request_count,updated_at)
           VALUES($1,now(),1,now())
           ON CONFLICT(key_hash) DO UPDATE SET
             request_count=CASE WHEN email_otp_rate_limits.window_started_at < now()-interval '15 minutes' THEN 1 ELSE email_otp_rate_limits.request_count+1 END,
             window_started_at=CASE WHEN email_otp_rate_limits.window_started_at < now()-interval '15 minutes' THEN now() ELSE email_otp_rate_limits.window_started_at END,
             updated_at=now()
           RETURNING request_count`, [item.key]);
        if (r.rows[0].request_count > item.limit) return false;
      }
      return true;
    });
    if (!allowed) throw new AppError('RATE_LIMITED', 'Too many OTP requests. Try again later.', 429);
    const code = newOtpCode();
    await ctx.db.query(
      `INSERT INTO email_otp_challenges(email,code_hash,expires_at)
       VALUES($1,$2,now()+interval '5 minutes')`,
      [email, otpHash(ctx.cfg.otpSecret, email, code)],
    );
    if (ctx.cfg.otpDevMode) ctx.log.info(`[otp-dev] email OTP generated for ${email}: ${code}`);
    if (ctx.cfg.otpDevMode && (!ctx.cfg.resendApiKey || !ctx.cfg.reportFromEmail)) return { ok: true, expires_in: 300, dev_otp: code };
    if (ctx.emailOtp) await ctx.emailOtp.sendOtp(email, code);
    return { ok: true, expires_in: 300, ...(ctx.cfg.otpDevMode ? { dev_otp: code } : {}) };
  });

  app.post('/auth/email/verify', {
    schema: {
      body: {
        type: 'object',
        required: ['email', 'otp'],
        additionalProperties: false,
        properties: {
          email: { type: 'string', format: 'email', maxLength: 254 },
          otp: { type: 'string', pattern: '^[0-9]{6}$' },
          expected_role: { enum: ['admin', 'brand', 'retailer', 'partner', 'rider', 'customer'] },
        },
      },
    },
  }, async (req, reply) => {
    authConfigured();
    const b = req.body as { email: string; otp: string; expected_role?: string };
    const email = b.email.trim().toLowerCase();
    const verified = await ctx.db.tx(async (db) => {
      const r = await db.query<{ id: string; code_hash: Buffer; expires_at: string; attempts: number }>(
        `SELECT id,code_hash,expires_at,attempts FROM email_otp_challenges
         WHERE lower(email)=lower($1) AND consumed_at IS NULL ORDER BY created_at DESC LIMIT 1 FOR UPDATE`, [email]);
      const row = r.rows[0];
      if (!row || new Date(row.expires_at).getTime() <= Date.now() || row.attempts >= 5) return false;
      const candidate = otpHash(ctx.cfg.otpSecret, email, b.otp);
      if (!row.code_hash.equals(candidate)) {
        await db.query('UPDATE email_otp_challenges SET attempts=attempts+1 WHERE id=$1', [row.id]);
        return false;
      }
      await db.query('UPDATE email_otp_challenges SET consumed_at=now() WHERE id=$1', [row.id]);
      return true;
    });
    if (!verified) throw new AppError('INVALID_OTP', 'The code is wrong, expired, or already used.');
    const u = await ctx.db.query<UserRow>(`SELECT ${USER_COLS} FROM users WHERE lower(email)=lower($1)`, [email]);
    if (!u.rows[0]) return { token: null, user: null, signup_token: signJwt({ sub: email, typ: 'email_signup', ...(b.expected_role ? { expected_role: b.expected_role } : {}) }, ctx.cfg.jwtSecret, ctx.cfg.signupTtlSec) };
    if (b.expected_role && u.rows[0].role !== b.expected_role) throw new AppError('NOT_ALLOWED', 'This account cannot sign in to this portal.', 403);
    const t = await ctx.db.tx((db) => issueTokens(ctx, db, u.rows[0]));
    setSessionCookies(reply, ctx, t);
    return { ...t, user: await withStatus(ctx.db, u.rows[0]) };
  });

  app.get('/auth/google/start', async (req) => {
    if (!ctx.googleOAuth) {
      throw new AppError('NOT_CONFIGURED', 'Google login not configured yet.', 503);
    }
    const query = req.query as { redirect_uri?: string };
    if (!query.redirect_uri) throw new AppError('BAD_REQUEST', 'redirect_uri is required.');
    let redirect: URL;
    try { redirect = new URL(query.redirect_uri); } catch { throw new AppError('BAD_REQUEST', 'redirect_uri is invalid.'); }
    if (redirect.protocol !== 'https:' && redirect.hostname !== 'localhost') {
      throw new AppError('BAD_REQUEST', 'Google redirect URI must use HTTPS.');
    }
    const allowedOrigins = ctx.cfg.corsOrigins.map((origin) => { try { return new URL(origin).origin; } catch { return ''; } });
    if (!allowedOrigins.includes(redirect.origin)) throw new AppError('BAD_REQUEST', 'Google redirect URI origin is not allowed.');
    const state = newRefreshToken();
    await ctx.db.query('INSERT INTO google_oauth_states(state_hash,expires_at) VALUES($1,now()+interval \'10 minutes\')', [hashToken(state)]);
    const url = new URL('https://accounts.google.com/o/oauth2/v2/auth');
    url.search = new URLSearchParams({
      client_id: ctx.cfg.googleClientId, redirect_uri: redirect.toString(),
      response_type: 'code', scope: 'openid email profile', state,
      prompt: 'select_account',
    }).toString();
    return { authorization_url: url.toString(), state };
  });

  app.post('/auth/google', {
    schema: { body: { type: 'object', required: ['code','redirect_uri','state'], additionalProperties: false,
      properties: { code: { type: 'string', minLength: 8, maxLength: 4096 }, redirect_uri: { type: 'string', format: 'uri', maxLength: 2048 }, state: { type: 'string', minLength: 32, maxLength: 200 }, expected_role: { enum: ['admin','brand','retailer','partner','rider','customer'] } } } },
  }, async (req, reply) => {
    const googleProvider = ctx.googleOAuth;
    if (!googleProvider) throw new AppError('NOT_CONFIGURED', 'Google login not configured yet.', 503);
    authConfigured();
    const b = req.body as { code: string; redirect_uri: string; state: string; expected_role?: string };
    let callbackOrigin = '';
    try { callbackOrigin = new URL(b.redirect_uri).origin; } catch { throw new AppError('BAD_REQUEST', 'Google redirect URI is invalid.'); }
    const allowedOrigins = ctx.cfg.corsOrigins.map((origin) => { try { return new URL(origin).origin; } catch { return ''; } });
    if (!allowedOrigins.includes(callbackOrigin)) throw new AppError('BAD_REQUEST', 'Google redirect URI origin is not allowed.');
    const consumedState = await ctx.db.query('DELETE FROM google_oauth_states WHERE state_hash=$1 AND expires_at>now() RETURNING state_hash', [hashToken(b.state)]);
    if (!consumedState.rowCount) throw new AppError('UNAUTHORIZED', 'Google login state is invalid or expired.');
    const identity = await googleProvider.exchangeCode(b.code, b.redirect_uri);
    const email = identity.email;
    const existing = await ctx.db.tx(async (db) => {
      const r = await db.query<UserRow>(`SELECT ${USER_COLS} FROM users WHERE google_sub=$1 OR lower(email)=lower($2) LIMIT 1 FOR UPDATE`, [identity.subject,email]);
      if (!r.rows[0]) return null;
      await db.query('UPDATE users SET google_sub=$1,email=COALESCE(email,$2) WHERE id=$3', [identity.subject,email,r.rows[0].id]);
      return r.rows[0];
    });
    if (!existing) return { token: null, user: null,
      signup_token: signJwt({ sub: email, typ: 'email_signup', google_sub: identity.subject, name: identity.name, ...(b.expected_role ? { expected_role: b.expected_role } : {}) }, ctx.cfg.jwtSecret, ctx.cfg.signupTtlSec), email };
    if (b.expected_role && existing.role !== b.expected_role) throw new AppError('NOT_ALLOWED', 'This account cannot sign in to this portal.', 403);
    const t = await ctx.db.tx((db) => issueTokens(ctx, db, existing));
    setSessionCookies(reply, ctx, t);
    return { ...t, user: await withStatus(ctx.db, existing) };
  });

  app.post('/auth/refresh', {
    schema: { body: { type: 'object', additionalProperties: false, properties: { refresh_token: { type: 'string', minLength: 20, maxLength: 200 } } } },
  }, async (req, reply) => {
    authConfigured();
    const refresh_token = (req.body as { refresh_token?: string } | undefined)?.refresh_token ?? readRefreshCookie(req);
    if (!refresh_token) throw new AppError('UNAUTHORIZED', 'Refresh session is missing.');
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
    setSessionCookies(reply, ctx, out);
    return out;
  });

  app.post('/auth/logout', {
    schema: { body: { type: 'object', additionalProperties: false, properties: { refresh_token: { type: 'string', maxLength: 200 } } } },
  }, async (req, reply) => {
    const refresh_token = (req.body as { refresh_token?: string } | undefined)?.refresh_token ?? readRefreshCookie(req);
    if (!refresh_token) throw new AppError('UNAUTHORIZED', 'Refresh session is missing.');
    await ctx.db.query('UPDATE sessions SET revoked_at = now() WHERE token_hash = $1 AND revoked_at IS NULL', [hashToken(refresh_token)]);
    reply.header('set-cookie', [
      'demandly_access=; HttpOnly; SameSite=None; Secure; Path=/api/v1; Max-Age=0',
      'demandly_refresh=; HttpOnly; SameSite=None; Secure; Path=/api/v1/auth; Max-Age=0',
    ]);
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
    authConfigured();
    const claims = verifyJwt(b.signup_token, ctx.cfg.jwtSecret, 'email_signup');
    const expectedRole = typeof claims.expected_role === 'string' ? claims.expected_role : null;
    if (expectedRole && expectedRole !== b.role) throw new AppError('NOT_ALLOWED', 'This sign-up link is for a different portal.', 403);
    const email = claims.sub;
    const googleSub = typeof claims.google_sub === 'string' ? claims.google_sub : null;
    const p = b.profile;
    const out = await ctx.db.tx(async (c) => {
      const ins = await c.query<UserRow>(
        `INSERT INTO users (phone, email, google_sub, name, role, language) VALUES (NULL,$1,$2,$3,$4,$5) RETURNING ${USER_COLS}`,
        [email, googleSub, b.name.trim(), b.role, b.language]);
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
      if ((e as { code?: string }).code === '23505') throw new AppError('BAD_REQUEST', 'This email is already registered. Log in instead.', 409);
      throw e;
    });
    setSessionCookies(reply, ctx, out.tokens);
    return reply.code(201).send({ ...out.tokens, user: { ...out.user, status: (out.profile as { status?: string } | null)?.status ?? (b.role === 'rider' ? 'pending' : 'approved') }, profile: out.profile });
  });
}

export { me };
 }, expected_role: { enum: ['admin','brand','retailer','partner','rider','customer'] } } } },
  }, async (req, reply) => {
    authConfigured();
    const b = req.body as { email: string; otp: string };
    const email = b.email.trim().toLowerCase();
    const verified = await ctx.db.tx(async (db) => {
      const r = await db.query<{ id: string; code_hash: Buffer; expires_at: string; attempts: number }>(
        `SELECT id,code_hash,expires_at,attempts FROM email_otp_challenges
         WHERE lower(email)=lower($1) AND consumed_at IS NULL ORDER BY created_at DESC LIMIT 1 FOR UPDATE`, [email]);
      const row = r.rows[0];
      if (!row || new Date(row.expires_at).getTime() <= Date.now() || row.attempts >= 5) return false;
      const candidate = otpHash(ctx.cfg.otpSecret, email, b.otp);
      if (!row.code_hash.equals(candidate)) {
        await db.query('UPDATE email_otp_challenges SET attempts=attempts+1 WHERE id=$1', [row.id]);
        return false;
      }
      await db.query('UPDATE email_otp_challenges SET consumed_at=now() WHERE id=$1', [row.id]);
      return true;
    });
    if (!verified) throw new AppError('INVALID_OTP', 'The code is wrong, expired, or already used.');
    const u = await ctx.db.query<UserRow>(`SELECT ${USER_COLS} FROM users WHERE lower(email)=lower($1)`, [email]);
    if (!u.rows[0]) return { token: null, user: null, signup_token: signJwt({ sub: email, typ: 'email_signup' }, ctx.cfg.jwtSecret, ctx.cfg.signupTtlSec) };
    const t = await ctx.db.tx((db) => issueTokens(ctx, db, u.rows[0]));
    setSessionCookies(reply, ctx, t);
    return { ...t, user: await withStatus(ctx.db, u.rows[0]) };
  });

  app.get('/auth/google/start', async (req) => {
    if (!ctx.googleOAuth) {
      throw new AppError('NOT_CONFIGURED', 'Google login not configured yet.', 503);
    }
    const query = req.query as { redirect_uri?: string };
    if (!query.redirect_uri) throw new AppError('BAD_REQUEST', 'redirect_uri is required.');
    let redirect: URL;
    try { redirect = new URL(query.redirect_uri); } catch { throw new AppError('BAD_REQUEST', 'redirect_uri is invalid.'); }
    if (redirect.protocol !== 'https:' && redirect.hostname !== 'localhost') {
      throw new AppError('BAD_REQUEST', 'Google redirect URI must use HTTPS.');
    }
    const allowedOrigins = ctx.cfg.corsOrigins.map((origin) => { try { return new URL(origin).origin; } catch { return ''; } });
    if (!allowedOrigins.includes(redirect.origin)) throw new AppError('BAD_REQUEST', 'Google redirect URI origin is not allowed.');
    const state = newRefreshToken();
    await ctx.db.query('INSERT INTO google_oauth_states(state_hash,expires_at) VALUES($1,now()+interval \'10 minutes\')', [hashToken(state)]);
    const url = new URL('https://accounts.google.com/o/oauth2/v2/auth');
    url.search = new URLSearchParams({
      client_id: ctx.cfg.googleClientId, redirect_uri: redirect.toString(),
      response_type: 'code', scope: 'openid email profile', state,
      prompt: 'select_account',
    }).toString();
    return { authorization_url: url.toString(), state };
  });

  app.post('/auth/google', {
    schema: { body: { type: 'object', required: ['code','redirect_uri','state'], additionalProperties: false,
      properties: { code: { type: 'string', minLength: 8, maxLength: 4096 }, redirect_uri: { type: 'string', format: 'uri', maxLength: 2048 }, state: { type: 'string', minLength: 32, maxLength: 200 } } } },
  }, async (req, reply) => {
    const googleProvider = ctx.googleOAuth;
    if (!googleProvider) throw new AppError('NOT_CONFIGURED', 'Google login not configured yet.', 503);
    authConfigured();
    const b = req.body as { code: string; redirect_uri: string; state: string };
    let callbackOrigin = '';
    try { callbackOrigin = new URL(b.redirect_uri).origin; } catch { throw new AppError('BAD_REQUEST', 'Google redirect URI is invalid.'); }
    const allowedOrigins = ctx.cfg.corsOrigins.map((origin) => { try { return new URL(origin).origin; } catch { return ''; } });
    if (!allowedOrigins.includes(callbackOrigin)) throw new AppError('BAD_REQUEST', 'Google redirect URI origin is not allowed.');
    const consumedState = await ctx.db.query('DELETE FROM google_oauth_states WHERE state_hash=$1 AND expires_at>now() RETURNING state_hash', [hashToken(b.state)]);
    if (!consumedState.rowCount) throw new AppError('UNAUTHORIZED', 'Google login state is invalid or expired.');
    const identity = await googleProvider.exchangeCode(b.code, b.redirect_uri);
    const email = identity.email;
    const existing = await ctx.db.tx(async (db) => {
      const r = await db.query<UserRow>(`SELECT ${USER_COLS} FROM users WHERE google_sub=$1 OR lower(email)=lower($2) LIMIT 1 FOR UPDATE`, [identity.subject,email]);
      if (!r.rows[0]) return null;
      await db.query('UPDATE users SET google_sub=$1,email=COALESCE(email,$2) WHERE id=$3', [identity.subject,email,r.rows[0].id]);
      return r.rows[0];
    });
    if (!existing) return { token: null, user: null,
      signup_token: signJwt({ sub: email, typ: 'email_signup', google_sub: identity.subject, name: identity.name }, ctx.cfg.jwtSecret, ctx.cfg.signupTtlSec) };
    const t = await ctx.db.tx((db) => issueTokens(ctx, db, existing));
    setSessionCookies(reply, ctx, t);
    return { ...t, user: await withStatus(ctx.db, existing) };
  });

  app.post('/auth/refresh', {
    schema: { body: { type: 'object', additionalProperties: false, properties: { refresh_token: { type: 'string', minLength: 20, maxLength: 200 } } } },
  }, async (req, reply) => {
    authConfigured();
    const refresh_token = (req.body as { refresh_token?: string } | undefined)?.refresh_token ?? readRefreshCookie(req);
    if (!refresh_token) throw new AppError('UNAUTHORIZED', 'Refresh session is missing.');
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
    setSessionCookies(reply, ctx, out);
    return out;
  });

  app.post('/auth/logout', {
    schema: { body: { type: 'object', additionalProperties: false, properties: { refresh_token: { type: 'string', maxLength: 200 } } } },
  }, async (req, reply) => {
    const refresh_token = (req.body as { refresh_token?: string } | undefined)?.refresh_token ?? readRefreshCookie(req);
    if (!refresh_token) throw new AppError('UNAUTHORIZED', 'Refresh session is missing.');
    await ctx.db.query('UPDATE sessions SET revoked_at = now() WHERE token_hash = $1 AND revoked_at IS NULL', [hashToken(refresh_token)]);
    reply.header('set-cookie', [
      'demandly_access=; HttpOnly; SameSite=None; Secure; Path=/api/v1; Max-Age=0',
      'demandly_refresh=; HttpOnly; SameSite=None; Secure; Path=/api/v1/auth; Max-Age=0',
    ]);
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
    authConfigured();
    const claims = verifyJwt(b.signup_token, ctx.cfg.jwtSecret, 'email_signup');
    const email = claims.sub;
    const googleSub = typeof claims.google_sub === 'string' ? claims.google_sub : null;
    const p = b.profile;
    const out = await ctx.db.tx(async (c) => {
      const ins = await c.query<UserRow>(
        `INSERT INTO users (phone, email, google_sub, name, role, language) VALUES (NULL,$1,$2,$3,$4,$5) RETURNING ${USER_COLS}`,
        [email, googleSub, b.name.trim(), b.role, b.language]);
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
      if ((e as { code?: string }).code === '23505') throw new AppError('BAD_REQUEST', 'This email is already registered. Log in instead.', 409);
      throw e;
    });
    setSessionCookies(reply, ctx, out.tokens);
    return reply.code(201).send({ ...out.tokens, user: { ...out.user, status: (out.profile as { status?: string } | null)?.status ?? (b.role === 'rider' ? 'pending' : 'approved') }, profile: out.profile });
  });
}

export { me };
 }, expected_role: { enum: ['admin','brand','retailer','partner','rider','customer'] } } },
  }, async (req, reply) => {
    authConfigured();
    const b = req.body as { email: string; otp: string; expected_role?: string };
    const email = b.email.trim().toLowerCase();
    const verified = await ctx.db.tx(async (db) => {
      const r = await db.query<{ id: string; code_hash: Buffer; expires_at: string; attempts: number }>(
        `SELECT id,code_hash,expires_at,attempts FROM email_otp_challenges
         WHERE lower(email)=lower($1) AND consumed_at IS NULL ORDER BY created_at DESC LIMIT 1 FOR UPDATE`, [email]);
      const row = r.rows[0];
      if (!row || new Date(row.expires_at).getTime() <= Date.now() || row.attempts >= 5) return false;
      const candidate = otpHash(ctx.cfg.otpSecret, email, b.otp);
      if (!row.code_hash.equals(candidate)) {
        await db.query('UPDATE email_otp_challenges SET attempts=attempts+1 WHERE id=$1', [row.id]);
        return false;
      }
      await db.query('UPDATE email_otp_challenges SET consumed_at=now() WHERE id=$1', [row.id]);
      return true;
    });
    if (!verified) throw new AppError('INVALID_OTP', 'The code is wrong, expired, or already used.');
    const u = await ctx.db.query<UserRow>(`SELECT ${USER_COLS} FROM users WHERE lower(email)=lower($1)`, [email]);
    if (!u.rows[0]) return { token: null, user: null, signup_token: signJwt({ sub: email, typ: 'email_signup', ...(b.expected_role ? { expected_role: b.expected_role } : {}) }, ctx.cfg.jwtSecret, ctx.cfg.signupTtlSec) };
    if (b.expected_role && u.rows[0].role !== b.expected_role) throw new AppError('NOT_ALLOWED', 'This account cannot sign in to this portal.', 403);
    const t = await ctx.db.tx((db) => issueTokens(ctx, db, u.rows[0]));
    setSessionCookies(reply, ctx, t);
    return { ...t, user: await withStatus(ctx.db, u.rows[0]) };
  });

  app.get('/auth/google/start', async (req) => {
    if (!ctx.googleOAuth) {
      throw new AppError('NOT_CONFIGURED', 'Google login not configured yet.', 503);
    }
    const query = req.query as { redirect_uri?: string };
    if (!query.redirect_uri) throw new AppError('BAD_REQUEST', 'redirect_uri is required.');
    let redirect: URL;
    try { redirect = new URL(query.redirect_uri); } catch { throw new AppError('BAD_REQUEST', 'redirect_uri is invalid.'); }
    if (redirect.protocol !== 'https:' && redirect.hostname !== 'localhost') {
      throw new AppError('BAD_REQUEST', 'Google redirect URI must use HTTPS.');
    }
    const allowedOrigins = ctx.cfg.corsOrigins.map((origin) => { try { return new URL(origin).origin; } catch { return ''; } });
    if (!allowedOrigins.includes(redirect.origin)) throw new AppError('BAD_REQUEST', 'Google redirect URI origin is not allowed.');
    const state = newRefreshToken();
    await ctx.db.query('INSERT INTO google_oauth_states(state_hash,expires_at) VALUES($1,now()+interval \'10 minutes\')', [hashToken(state)]);
    const url = new URL('https://accounts.google.com/o/oauth2/v2/auth');
    url.search = new URLSearchParams({
      client_id: ctx.cfg.googleClientId, redirect_uri: redirect.toString(),
      response_type: 'code', scope: 'openid email profile', state,
      prompt: 'select_account',
    }).toString();
    return { authorization_url: url.toString(), state };
  });

  app.post('/auth/google', {
    schema: { body: { type: 'object', required: ['code','redirect_uri','state'], additionalProperties: false,
      properties: { code: { type: 'string', minLength: 8, maxLength: 4096 }, redirect_uri: { type: 'string', format: 'uri', maxLength: 2048 }, state: { type: 'string', minLength: 32, maxLength: 200 }, expected_role: { enum: ['admin','brand','retailer','partner','rider','customer'] } } } },
  }, async (req, reply) => {
    const googleProvider = ctx.googleOAuth;
    if (!googleProvider) throw new AppError('NOT_CONFIGURED', 'Google login not configured yet.', 503);
    authConfigured();
    const b = req.body as { code: string; redirect_uri: string; state: string; expected_role?: string };
    let callbackOrigin = '';
    try { callbackOrigin = new URL(b.redirect_uri).origin; } catch { throw new AppError('BAD_REQUEST', 'Google redirect URI is invalid.'); }
    const allowedOrigins = ctx.cfg.corsOrigins.map((origin) => { try { return new URL(origin).origin; } catch { return ''; } });
    if (!allowedOrigins.includes(callbackOrigin)) throw new AppError('BAD_REQUEST', 'Google redirect URI origin is not allowed.');
    const consumedState = await ctx.db.query('DELETE FROM google_oauth_states WHERE state_hash=$1 AND expires_at>now() RETURNING state_hash', [hashToken(b.state)]);
    if (!consumedState.rowCount) throw new AppError('UNAUTHORIZED', 'Google login state is invalid or expired.');
    const identity = await googleProvider.exchangeCode(b.code, b.redirect_uri);
    const email = identity.email;
    const existing = await ctx.db.tx(async (db) => {
      const r = await db.query<UserRow>(`SELECT ${USER_COLS} FROM users WHERE google_sub=$1 OR lower(email)=lower($2) LIMIT 1 FOR UPDATE`, [identity.subject,email]);
      if (!r.rows[0]) return null;
      await db.query('UPDATE users SET google_sub=$1,email=COALESCE(email,$2) WHERE id=$3', [identity.subject,email,r.rows[0].id]);
      return r.rows[0];
    });
    if (!existing) return { token: null, user: null,
      signup_token: signJwt({ sub: email, typ: 'email_signup', google_sub: identity.subject, name: identity.name, ...(b.expected_role ? { expected_role: b.expected_role } : {}) }, ctx.cfg.jwtSecret, ctx.cfg.signupTtlSec), email };
    if (b.expected_role && existing.role !== b.expected_role) throw new AppError('NOT_ALLOWED', 'This account cannot sign in to this portal.', 403);
    const t = await ctx.db.tx((db) => issueTokens(ctx, db, existing));
    setSessionCookies(reply, ctx, t);
    return { ...t, user: await withStatus(ctx.db, existing) };
  });

  app.post('/auth/refresh', {
    schema: { body: { type: 'object', additionalProperties: false, properties: { refresh_token: { type: 'string', minLength: 20, maxLength: 200 } } } },
  }, async (req, reply) => {
    authConfigured();
    const refresh_token = (req.body as { refresh_token?: string } | undefined)?.refresh_token ?? readRefreshCookie(req);
    if (!refresh_token) throw new AppError('UNAUTHORIZED', 'Refresh session is missing.');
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
    setSessionCookies(reply, ctx, out);
    return out;
  });

  app.post('/auth/logout', {
    schema: { body: { type: 'object', additionalProperties: false, properties: { refresh_token: { type: 'string', maxLength: 200 } } } },
  }, async (req, reply) => {
    const refresh_token = (req.body as { refresh_token?: string } | undefined)?.refresh_token ?? readRefreshCookie(req);
    if (!refresh_token) throw new AppError('UNAUTHORIZED', 'Refresh session is missing.');
    await ctx.db.query('UPDATE sessions SET revoked_at = now() WHERE token_hash = $1 AND revoked_at IS NULL', [hashToken(refresh_token)]);
    reply.header('set-cookie', [
      'demandly_access=; HttpOnly; SameSite=None; Secure; Path=/api/v1; Max-Age=0',
      'demandly_refresh=; HttpOnly; SameSite=None; Secure; Path=/api/v1/auth; Max-Age=0',
    ]);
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
    authConfigured();
    const claims = verifyJwt(b.signup_token, ctx.cfg.jwtSecret, 'email_signup');
    const expectedRole = typeof claims.expected_role === 'string' ? claims.expected_role : null;
    if (expectedRole && expectedRole !== b.role) throw new AppError('NOT_ALLOWED', 'This sign-up link is for a different portal.', 403);
    const email = claims.sub;
    const googleSub = typeof claims.google_sub === 'string' ? claims.google_sub : null;
    const p = b.profile;
    const out = await ctx.db.tx(async (c) => {
      const ins = await c.query<UserRow>(
        `INSERT INTO users (phone, email, google_sub, name, role, language) VALUES (NULL,$1,$2,$3,$4,$5) RETURNING ${USER_COLS}`,
        [email, googleSub, b.name.trim(), b.role, b.language]);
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
      if ((e as { code?: string }).code === '23505') throw new AppError('BAD_REQUEST', 'This email is already registered. Log in instead.', 409);
      throw e;
    });
    setSessionCookies(reply, ctx, out.tokens);
    return reply.code(201).send({ ...out.tokens, user: { ...out.user, status: (out.profile as { status?: string } | null)?.status ?? (b.role === 'rider' ? 'pending' : 'approved') }, profile: out.profile });
  });
}

export { me };
 }, expected_role: { enum: ['admin','brand','retailer','partner','rider','customer'] } } } },
  }, async (req, reply) => {
    authConfigured();
    const b = req.body as { email: string; otp: string };
    const email = b.email.trim().toLowerCase();
    const verified = await ctx.db.tx(async (db) => {
      const r = await db.query<{ id: string; code_hash: Buffer; expires_at: string; attempts: number }>(
        `SELECT id,code_hash,expires_at,attempts FROM email_otp_challenges
         WHERE lower(email)=lower($1) AND consumed_at IS NULL ORDER BY created_at DESC LIMIT 1 FOR UPDATE`, [email]);
      const row = r.rows[0];
      if (!row || new Date(row.expires_at).getTime() <= Date.now() || row.attempts >= 5) return false;
      const candidate = otpHash(ctx.cfg.otpSecret, email, b.otp);
      if (!row.code_hash.equals(candidate)) {
        await db.query('UPDATE email_otp_challenges SET attempts=attempts+1 WHERE id=$1', [row.id]);
        return false;
      }
      await db.query('UPDATE email_otp_challenges SET consumed_at=now() WHERE id=$1', [row.id]);
      return true;
    });
    if (!verified) throw new AppError('INVALID_OTP', 'The code is wrong, expired, or already used.');
    const u = await ctx.db.query<UserRow>(`SELECT ${USER_COLS} FROM users WHERE lower(email)=lower($1)`, [email]);
    if (!u.rows[0]) return { token: null, user: null, signup_token: signJwt({ sub: email, typ: 'email_signup' }, ctx.cfg.jwtSecret, ctx.cfg.signupTtlSec) };
    const t = await ctx.db.tx((db) => issueTokens(ctx, db, u.rows[0]));
    setSessionCookies(reply, ctx, t);
    return { ...t, user: await withStatus(ctx.db, u.rows[0]) };
  });

  app.get('/auth/google/start', async (req) => {
    if (!ctx.googleOAuth) {
      throw new AppError('NOT_CONFIGURED', 'Google login not configured yet.', 503);
    }
    const query = req.query as { redirect_uri?: string };
    if (!query.redirect_uri) throw new AppError('BAD_REQUEST', 'redirect_uri is required.');
    let redirect: URL;
    try { redirect = new URL(query.redirect_uri); } catch { throw new AppError('BAD_REQUEST', 'redirect_uri is invalid.'); }
    if (redirect.protocol !== 'https:' && redirect.hostname !== 'localhost') {
      throw new AppError('BAD_REQUEST', 'Google redirect URI must use HTTPS.');
    }
    const allowedOrigins = ctx.cfg.corsOrigins.map((origin) => { try { return new URL(origin).origin; } catch { return ''; } });
    if (!allowedOrigins.includes(redirect.origin)) throw new AppError('BAD_REQUEST', 'Google redirect URI origin is not allowed.');
    const state = newRefreshToken();
    await ctx.db.query('INSERT INTO google_oauth_states(state_hash,expires_at) VALUES($1,now()+interval \'10 minutes\')', [hashToken(state)]);
    const url = new URL('https://accounts.google.com/o/oauth2/v2/auth');
    url.search = new URLSearchParams({
      client_id: ctx.cfg.googleClientId, redirect_uri: redirect.toString(),
      response_type: 'code', scope: 'openid email profile', state,
      prompt: 'select_account',
    }).toString();
    return { authorization_url: url.toString(), state };
  });

  app.post('/auth/google', {
    schema: { body: { type: 'object', required: ['code','redirect_uri','state'], additionalProperties: false,
      properties: { code: { type: 'string', minLength: 8, maxLength: 4096 }, redirect_uri: { type: 'string', format: 'uri', maxLength: 2048 }, state: { type: 'string', minLength: 32, maxLength: 200 } } } },
  }, async (req, reply) => {
    const googleProvider = ctx.googleOAuth;
    if (!googleProvider) throw new AppError('NOT_CONFIGURED', 'Google login not configured yet.', 503);
    authConfigured();
    const b = req.body as { code: string; redirect_uri: string; state: string };
    let callbackOrigin = '';
    try { callbackOrigin = new URL(b.redirect_uri).origin; } catch { throw new AppError('BAD_REQUEST', 'Google redirect URI is invalid.'); }
    const allowedOrigins = ctx.cfg.corsOrigins.map((origin) => { try { return new URL(origin).origin; } catch { return ''; } });
    if (!allowedOrigins.includes(callbackOrigin)) throw new AppError('BAD_REQUEST', 'Google redirect URI origin is not allowed.');
    const consumedState = await ctx.db.query('DELETE FROM google_oauth_states WHERE state_hash=$1 AND expires_at>now() RETURNING state_hash', [hashToken(b.state)]);
    if (!consumedState.rowCount) throw new AppError('UNAUTHORIZED', 'Google login state is invalid or expired.');
    const identity = await googleProvider.exchangeCode(b.code, b.redirect_uri);
    const email = identity.email;
    const existing = await ctx.db.tx(async (db) => {
      const r = await db.query<UserRow>(`SELECT ${USER_COLS} FROM users WHERE google_sub=$1 OR lower(email)=lower($2) LIMIT 1 FOR UPDATE`, [identity.subject,email]);
      if (!r.rows[0]) return null;
      await db.query('UPDATE users SET google_sub=$1,email=COALESCE(email,$2) WHERE id=$3', [identity.subject,email,r.rows[0].id]);
      return r.rows[0];
    });
    if (!existing) return { token: null, user: null,
      signup_token: signJwt({ sub: email, typ: 'email_signup', google_sub: identity.subject, name: identity.name }, ctx.cfg.jwtSecret, ctx.cfg.signupTtlSec) };
    const t = await ctx.db.tx((db) => issueTokens(ctx, db, existing));
    setSessionCookies(reply, ctx, t);
    return { ...t, user: await withStatus(ctx.db, existing) };
  });

  app.post('/auth/refresh', {
    schema: { body: { type: 'object', additionalProperties: false, properties: { refresh_token: { type: 'string', minLength: 20, maxLength: 200 } } } },
  }, async (req, reply) => {
    authConfigured();
    const refresh_token = (req.body as { refresh_token?: string } | undefined)?.refresh_token ?? readRefreshCookie(req);
    if (!refresh_token) throw new AppError('UNAUTHORIZED', 'Refresh session is missing.');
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
    setSessionCookies(reply, ctx, out);
    return out;
  });

  app.post('/auth/logout', {
    schema: { body: { type: 'object', additionalProperties: false, properties: { refresh_token: { type: 'string', maxLength: 200 } } } },
  }, async (req, reply) => {
    const refresh_token = (req.body as { refresh_token?: string } | undefined)?.refresh_token ?? readRefreshCookie(req);
    if (!refresh_token) throw new AppError('UNAUTHORIZED', 'Refresh session is missing.');
    await ctx.db.query('UPDATE sessions SET revoked_at = now() WHERE token_hash = $1 AND revoked_at IS NULL', [hashToken(refresh_token)]);
    reply.header('set-cookie', [
      'demandly_access=; HttpOnly; SameSite=None; Secure; Path=/api/v1; Max-Age=0',
      'demandly_refresh=; HttpOnly; SameSite=None; Secure; Path=/api/v1/auth; Max-Age=0',
    ]);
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
    authConfigured();
    const claims = verifyJwt(b.signup_token, ctx.cfg.jwtSecret, 'email_signup');
    const email = claims.sub;
    const googleSub = typeof claims.google_sub === 'string' ? claims.google_sub : null;
    const p = b.profile;
    const out = await ctx.db.tx(async (c) => {
      const ins = await c.query<UserRow>(
        `INSERT INTO users (phone, email, google_sub, name, role, language) VALUES (NULL,$1,$2,$3,$4,$5) RETURNING ${USER_COLS}`,
        [email, googleSub, b.name.trim(), b.role, b.language]);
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
      if ((e as { code?: string }).code === '23505') throw new AppError('BAD_REQUEST', 'This email is already registered. Log in instead.', 409);
      throw e;
    });
    setSessionCookies(reply, ctx, out.tokens);
    return reply.code(201).send({ ...out.tokens, user: { ...out.user, status: (out.profile as { status?: string } | null)?.status ?? (b.role === 'rider' ? 'pending' : 'approved') }, profile: out.profile });
  });
}

export { me };
