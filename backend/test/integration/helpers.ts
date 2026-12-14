import { createHmac, randomUUID } from 'node:crypto';
import type { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { loadConfig, type Config } from '../../src/config.js';
import { MockSms } from '../../src/adapters/sms.js';
import { MockRazorpay } from '../../src/adapters/razorpay.js';
import { signJwt } from '../../src/crypto.js';
import type { Ctx } from '../../src/context.js';

/** Integration tests need a migrated database and a login role that is a member of demandly_app. */
export const DB_URL = process.env.TEST_DATABASE_URL ?? process.env.DATABASE_URL;
export const skip = DB_URL ? false : 'set TEST_DATABASE_URL (migrated DB, role in demandly_app) to run integration tests';

export const SECRETS = { JWT_SECRET: 'j'.repeat(40), OTP_SECRET: 'o'.repeat(40), RAZORPAY_WEBHOOK_SECRET: 'whsec_test' };

export interface Harness { app: FastifyInstance; ctx: Ctx; cfg: Config; sms: MockSms; gw: MockRazorpay; close(): Promise<void> }

export async function start(over: Record<string, string> = {}): Promise<Harness> {
  const cfg = loadConfig({
    NODE_ENV: 'test', DATABASE_URL: DB_URL, OPENAI_API_KEY: 'sk-test-only-not-a-real-key', ...SECRETS, RAZORPAY_KEY_ID: 'rzp_test', RAZORPAY_KEY_SECRET: 'secret',
    DEV_FIXED_OTP: '', AUTH_RATE_LIMIT_PER_MINUTE: '0', ...over,
  });
  const sms = new MockSms(); const gw = new MockRazorpay(cfg);
  const { app, ctx } = await buildApp({ cfg, sms, gateway: gw });
  return { app, ctx, cfg, sms, gw, close: () => app.close() };
}

export const uuid = randomUUID;
export const phone = () => `+91${Math.floor(7e9 + Math.random() * 2e9)}`;
const H = (token?: string, key?: string) => ({ ...(token ? { authorization: `Bearer ${token}` } : {}), ...(key ? { 'idempotency-key': key } : {}) });

export async function call(h: Harness, method: 'GET' | 'POST' | 'PATCH', url: string, o: { token?: string; body?: unknown; key?: string; headers?: Record<string, string> } = {}) {
  const res = await h.app.inject({ method, url: `/api/v1${url}`, headers: { ...H(o.token, o.key), ...(o.headers ?? {}) }, payload: o.body as any });
  return { status: res.statusCode, body: res.body ? JSON.parse(res.body) : null, raw: res.body };
}

/** Full OTP login/registration, returns tokens. */
export async function signup(h: Harness, role: 'brand' | 'retailer', n = 'Test') {
  const ph = phone();
  await call(h, 'POST', '/auth/otp', { body: { phone: ph } });
  const code = /code is (\d{6})/.exec(h.sms.sent.filter((m) => m.phone === ph).at(-1)!.text)![1];
  const v = await call(h, 'POST', '/auth/verify', { body: { phone: ph, otp: code } });
  const profile = role === 'brand'
    ? { name: `${n} Brand ${Date.now()}` }
    : { shop_name: `${n} Shop`, category: 'kirana', address: '12 Main Road', pincode: '500032' };
  const r = await call(h, 'POST', '/auth/register', { body: { signup_token: v.body.signup_token, name: n, role, language: 'en', profile } });
  return { phone: ph, ...r.body, status: r.status } as { phone: string; token: string; refresh_token: string; user: { id: string }; profile: { id: string }; status: number };
}

/** An admin is created directly (admins are never self-registered) and given a token signed with the test secret. */
export async function makeAdmin(h: Harness) {
  const r = await h.ctx.db.query<{ id: string }>(`INSERT INTO users (phone, name, role) VALUES ($1,'Test Admin','admin') RETURNING id`, [phone()]);
  return signJwt({ sub: r.rows[0].id, typ: 'access', role: 'admin' }, h.cfg.jwtSecret, 900);
}

export async function approve(h: Harness, admin: string, kind: 'brands' | 'retailers', id: string) {
  const r = await call(h, 'PATCH', `/admin/${kind}/${id}`, { token: admin, body: { status: 'approved' } });
  if (r.status !== 200) throw new Error(`approve failed ${r.status} ${r.raw}`);
}

export interface World { admin: string; brand: Awaited<ReturnType<typeof signup>>; shop: Awaited<ReturnType<typeof signup>>; productId: string; qrs: string[] }

/** Approved brand with a product and a batch, an approved shop, and `qty` units received into the shop's stock. */
export async function world(h: Harness, qty = 5, mrp = 10000): Promise<World> {
  const admin = await makeAdmin(h);
  const brand = await signup(h, 'brand'); const shop = await signup(h, 'retailer');
  await approve(h, admin, 'brands', brand.profile.id); await approve(h, admin, 'retailers', shop.profile.id);
  const p = await call(h, 'POST', '/products', { token: brand.token, body: { sku: `SKU-${uuid().slice(0, 8)}`, name: 'Test Product', mrp_paise: mrp, retailer_margin_bps: 2000, platform_fee_bps: 500 } });
  if (p.status !== 201) throw new Error(`product failed ${p.raw}`);
  const today = new Date(); const exp = new Date(today.getTime() + 180 * 864e5).toISOString().slice(0, 10);
  const b = await call(h, 'POST', `/products/${p.body.id}/batches`, { token: brand.token, key: uuid(), body: { batch_no: `B-${uuid().slice(0, 6)}`, mfg_date: new Date(today.getTime() - 10 * 864e5).toISOString().slice(0, 10), expiry_date: exp, quantity: qty } });
  if (b.status !== 201) throw new Error(`batch failed ${b.raw}`);
  const qrs: string[] = b.body.qr_codes;
  const d = await call(h, 'POST', '/admin/dispatch', { token: admin, key: uuid(), body: { retailer_id: shop.profile.id, qr_codes: qrs } });
  if (d.status !== 200) throw new Error(`dispatch failed ${d.raw}`);
  const rc = await call(h, 'POST', '/stock/receive', { token: shop.token, key: uuid(), body: { qr_codes: qrs } });
  if (rc.status !== 200) throw new Error(`receive failed ${rc.raw}`);
  return { admin, brand, shop, productId: p.body.id, qrs };
}

export function razorpayEvent(h: Harness, o: { event?: string; order_id: string; payment_id: string; amount: number; eventId?: string; currency?: string; secret?: string }) {
  const body = JSON.stringify({ event: o.event ?? 'payment.captured', payload: { payment: { entity: { id: o.payment_id, order_id: o.order_id, amount: o.amount, currency: o.currency ?? 'INR' } } } });
  const sig = createHmac('sha256', o.secret ?? h.cfg.razorpayWebhookSecret).update(body).digest('hex');
  return h.app.inject({ method: 'POST', url: '/api/v1/webhooks/razorpay', payload: body,
    headers: { 'content-type': 'application/json', 'x-razorpay-signature': sig, 'x-razorpay-event-id': o.eventId ?? `evt_${uuid()}` } });
}
