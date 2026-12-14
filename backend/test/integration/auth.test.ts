import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { call, phone, signup, skip, start, type Harness } from './helpers.js';
import { signJwt } from '../../src/crypto.js';

let h: Harness;
before(async () => { if (!skip) h = await start(); });
after(async () => { if (h) await h.close(); });

test('otp -> verify -> register -> /me', { skip }, async () => {
  const s = await signup(h, 'retailer');
  assert.equal(s.status, 201);
  const me = await call(h, 'GET', '/me', { token: s.token });
  assert.equal(me.status, 200);
  assert.equal(me.body.user.role, 'retailer');
  assert.equal(me.body.profile.status, 'pending');
});

test('wrong otp is rejected; existing user gets a token, new user a signup_token', { skip }, async () => {
  const ph = phone();
  await call(h, 'POST', '/auth/otp', { body: { phone: ph } });
  const bad = await call(h, 'POST', '/auth/verify', { body: { phone: ph, otp: '000000' } });
  assert.equal(bad.status, 401); assert.equal(bad.body.error.code, 'INVALID_OTP');
  const s = await signup(h, 'brand');
  await call(h, 'POST', '/auth/otp', { body: { phone: s.phone } });
  const code = /(\d{6})/.exec(h.sms.sent.at(-1)!.text)![1];
  const v = await call(h, 'POST', '/auth/verify', { body: { phone: s.phone, otp: code } });
  assert.ok(v.body.token); assert.equal(v.body.user.id, s.user.id); assert.equal(v.body.signup_token, undefined);
});

test('otp is single use and limited to 5 per hour per phone', { skip }, async () => {
  const ph = phone();
  for (let i = 0; i < 5; i++) assert.equal((await call(h, 'POST', '/auth/otp', { body: { phone: ph } })).status, 200);
  const r = await call(h, 'POST', '/auth/otp', { body: { phone: ph } });
  assert.equal(r.status, 429); assert.equal(r.body.error.code, 'OTP_RATE_LIMIT');
  const code = /(\d{6})/.exec(h.sms.sent.at(-1)!.text)![1];
  assert.equal((await call(h, 'POST', '/auth/verify', { body: { phone: ph, otp: code } })).status, 200);
  assert.equal((await call(h, 'POST', '/auth/verify', { body: { phone: ph, otp: code } })).body.error.code, 'INVALID_OTP');
});

test('register cannot be forged: bad signup token, role admin, extra fields', { skip }, async () => {
  const body = { signup_token: 'x.y.z', name: 'A', role: 'retailer', language: 'en', profile: {} };
  assert.equal((await call(h, 'POST', '/auth/register', { body })).status, 401);
  const forged = signJwt({ sub: phone(), typ: 'access' }, h.cfg.jwtSecret, 60);           // wrong token type
  assert.equal((await call(h, 'POST', '/auth/register', { body: { ...body, signup_token: forged } })).status, 401);
  const ok = signJwt({ sub: phone(), typ: 'signup' }, h.cfg.jwtSecret, 60);
  assert.equal((await call(h, 'POST', '/auth/register', { body: { ...body, signup_token: ok, role: 'admin' } })).status, 400);
  assert.equal((await call(h, 'POST', '/auth/register', { body: { ...body, signup_token: ok, profile: { shop_name: 'S', category: 'k', address: 'abc', pincode: '12' } } })).status, 400);
});

test('the same signup token cannot register twice', { skip }, async () => {
  const tok = signJwt({ sub: phone(), typ: 'signup' }, h.cfg.jwtSecret, 60);
  const body = { signup_token: tok, name: 'A', role: 'brand', language: 'hi', profile: { name: 'Dup Brand' } };
  assert.equal((await call(h, 'POST', '/auth/register', { body })).status, 201);
  assert.equal((await call(h, 'POST', '/auth/register', { body })).status, 409);
});

test('refresh rotates; replaying an old refresh token ends all sessions', { skip }, async () => {
  const s = await signup(h, 'retailer');
  const r1 = await call(h, 'POST', '/auth/refresh', { body: { refresh_token: s.refresh_token } });
  assert.equal(r1.status, 200); assert.notEqual(r1.body.refresh_token, s.refresh_token);
  assert.equal((await call(h, 'POST', '/auth/refresh', { body: { refresh_token: s.refresh_token } })).status, 401);   // replay
  assert.equal((await call(h, 'POST', '/auth/refresh', { body: { refresh_token: r1.body.refresh_token } })).status, 401); // family revoked
});

test('protected routes need a valid, unexpired token', { skip }, async () => {
  assert.equal((await call(h, 'GET', '/me')).status, 401);
  assert.equal((await call(h, 'GET', '/me', { token: 'garbage' })).status, 401);
  const expired = signJwt({ sub: 'u', typ: 'access', role: 'retailer' }, h.cfg.jwtSecret, 60, Date.now() - 120_000);
  assert.equal((await call(h, 'GET', '/me', { token: expired })).body.error.code, 'UNAUTHORIZED');
});
