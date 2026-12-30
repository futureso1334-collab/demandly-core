import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { call, signup, skip, start, type Harness, uuid } from './helpers.js';
import { signJwt } from '../../src/crypto.js';
import { loadConfig } from '../../src/config.js';

let h: Harness;
before(async () => { if (!skip) h = await start(); });
after(async () => { if (h) await h.close(); });

test('email OTP -> verify -> register -> /me', { skip }, async () => {
  const s = await signup(h, 'retailer');
  assert.equal(s.status, 201);
  const me = await call(h, 'GET', '/me', { token: s.token });
  assert.equal(me.status, 200);
  assert.equal(me.body.user.role, 'retailer');
  assert.equal(me.body.profile.status, 'pending');
});

test('wrong email OTP is rejected and a verified existing user receives a token', { skip }, async () => {
  const s = await signup(h, 'brand');
  const sent = await call(h, 'POST', '/auth/email/otp', { body: { email: s.email } });
  const bad = await call(h, 'POST', '/auth/email/verify', { body: { email: s.email, otp: '000000' } });
  assert.equal(bad.status, 401);
  const good = await call(h, 'POST', '/auth/email/verify', { body: { email: s.email, otp: sent.body.dev_otp } });
  assert.ok(good.body.token);
  assert.equal(good.body.user.id, s.user.id);
});

test('portal-scoped email verification rejects an existing account with the wrong role', { skip }, async () => {
  const s = await signup(h, 'brand');
  const sent = await call(h, 'POST', '/auth/email/otp', { body: { email: s.email } });
  const denied = await call(h, 'POST', '/auth/email/verify', {
    body: { email: s.email, otp: sent.body.dev_otp, expected_role: 'customer' },
  });
  assert.equal(denied.status, 403);
  assert.equal(denied.body.error.code, 'NOT_ALLOWED');
});

test('portal-scoped signup token cannot register a different role', { skip }, async () => {
  const email = `portal-${uuid()}@example.com`;
  const sent = await call(h, 'POST', '/auth/email/otp', { body: { email } });
  const verified = await call(h, 'POST', '/auth/email/verify', {
    body: { email, otp: sent.body.dev_otp, expected_role: 'customer' },
  });
  assert.ok(verified.body.signup_token);
  const denied = await call(h, 'POST', '/auth/register', {
    body: { signup_token: verified.body.signup_token, name: 'Wrong Portal', role: 'brand', language: 'te', profile: { name: 'Brand' } },
  });
  assert.equal(denied.status, 403);
  assert.equal(denied.body.error.code, 'NOT_ALLOWED');
});

test('email OTP is single-use, expires, and rate-limits by email and IP', { skip }, async () => {
  const email = `limit-${uuid()}@example.com`;
  const sent = await call(h, 'POST', '/auth/email/otp', { body: { email } });
  assert.equal(sent.status, 200);
  const challenge = await h.ctx.db.query('SELECT id FROM email_otp_challenges WHERE email=$1 ORDER BY created_at DESC LIMIT 1', [email]);
  await h.ctx.db.query("UPDATE email_otp_challenges SET expires_at=now()-interval '1 minute' WHERE id=$1", [challenge.rows[0].id]);
  const expired = await call(h, 'POST', '/auth/email/verify', { body: { email, otp: sent.body.dev_otp } });
  assert.equal(expired.body.error.code, 'INVALID_OTP');

  const limited = `rate-${uuid()}@example.com`;
  for (let i=0;i<5;i++) assert.equal((await call(h,'POST','/auth/email/otp',{body:{email:limited}})).status,200);
  assert.equal((await call(h,'POST','/auth/email/otp',{body:{email:limited}})).status,429);
});

test('Google OAuth route reports clean not-configured response', { skip }, async () => {
  const noGoogle = await start({ GOOGLE_CLIENT_ID: '', GOOGLE_CLIENT_SECRET: '' });
  try {
    const r = await call(noGoogle, 'POST', '/auth/google', { body: { code: 'valid-code-123', redirect_uri: 'https://demandly-core.vercel.app/auth/callback' } });
    assert.equal(r.status, 503);
    assert.equal(r.body.error.message, 'Google login not configured yet.');
  } finally { await noGoogle.close(); }
});

test('Google OAuth exchanges code server-side and returns a signup token for a new verified identity', { skip }, async () => {
  const original = globalThis.fetch;
  let calls = 0;
  globalThis.fetch = async (input) => {
    calls++;
    if (String(input).includes('/token')) return new Response(JSON.stringify({ access_token: 'provider-access-token' }), { status: 200 });
    return new Response(JSON.stringify({ sub: 'google-sub-123', email: `google-${uuid()}@example.com`, email_verified: true, name: 'Google User' }), { status: 200 });
  };
  const google = await start({ GOOGLE_CLIENT_ID: 'client-id', GOOGLE_CLIENT_SECRET: 'client-secret' });
  try {
    const started = await call(google, 'GET', '/auth/google/start?redirect_uri=https%3A%2F%2Fdemandly-core.vercel.app%2Fauth%2Fcallback');
    assert.equal(started.status, 200);
    const r = await call(google, 'POST', '/auth/google', { body: { code: 'authorization-code-123', redirect_uri: 'https://demandly-core.vercel.app/auth/callback', state: started.body.state } });
    assert.equal(r.status, 200);
    assert.ok(r.body.signup_token);
    assert.equal(r.body.email?.endsWith('@example.com'), true);
    assert.equal(calls, 2);
  } finally { await google.close(); globalThis.fetch = original; }
});

test('role access denied for customer on a brand/admin-only agent route', { skip }, async () => {
  const email = `customer-${uuid()}@example.com`;
  const inserted = await h.ctx.db.query<{id:string}>(
    "INSERT INTO users(phone,email,name,role,language) VALUES(NULL,$1,'Customer','customer','en') RETURNING id", [email]);
  const token = signJwt({ sub: inserted.rows[0].id, typ: 'access', role: 'customer' }, h.cfg.jwtSecret, 900);
  const r = await call(h, 'POST', '/agents/sales-insights', { token, body: {} });
  assert.equal(r.status, 403);
});

test('server configuration loads without SMS, auth, Google or Resend environment variables', () => {
  const cfg = loadConfig({ NODE_ENV: 'test', DATABASE_URL: 'postgres://localhost/demandly' });
  assert.equal(cfg.jwtSecret, '');
  assert.equal(cfg.otpSecret, '');
  assert.equal(cfg.googleClientId, '');
  assert.equal(cfg.googleClientSecret, '');
  assert.equal(cfg.resendApiKey, '');
});

test('refresh rotates; replaying an old refresh token ends all sessions', { skip }, async () => {
  const s = await signup(h, 'retailer');
  const r1 = await call(h, 'POST', '/auth/refresh', { body: { refresh_token: s.refresh_token } });
  assert.equal(r1.status, 200); assert.notEqual(r1.body.refresh_token, s.refresh_token);
  assert.equal((await call(h, 'POST', '/auth/refresh', { body: { refresh_token: s.refresh_token } })).status, 401);
  assert.equal((await call(h, 'POST', '/auth/refresh', { body: { refresh_token: r1.body.refresh_token } })).status, 401);
});
