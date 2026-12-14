import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { hmacHex, otpHash, signJwt, verifyJwt, verifyRazorpayWebhook, hashToken, newOtpCode } from '../../src/crypto.js';
import { AppError } from '../../src/errors.js';

const SECRET = 'a'.repeat(40);

test('jwt round trip', () => {
  const t = signJwt({ sub: 'u1', typ: 'access', role: 'retailer' }, SECRET, 60);
  const c = verifyJwt(t, SECRET, 'access');
  assert.equal(c.sub, 'u1'); assert.equal(c.role, 'retailer');
});

test('jwt rejects tampering, wrong secret, wrong type, expiry', () => {
  const t = signJwt({ sub: 'u1', typ: 'access' }, SECRET, 60, 1_000_000);
  const [h, b, s] = t.split('.');
  const forged = Buffer.from(JSON.stringify({ sub: 'u1', typ: 'access', role: 'admin', iat: 1000, exp: 1060 })).toString('base64url');
  for (const bad of [`${h}.${forged}.${s}`, t.slice(0, -2) + 'xx', 'a.b', '']) {
    assert.throws(() => verifyJwt(bad, SECRET, 'access', 1_000_000 + 1000), (e: AppError) => e.code === 'UNAUTHORIZED');
  }
  assert.throws(() => verifyJwt(t, 'b'.repeat(40), 'access', 1_000_000 + 1000), (e: AppError) => e.code === 'UNAUTHORIZED');
  assert.throws(() => verifyJwt(t, SECRET, 'signup', 1_000_000 + 1000), (e: AppError) => e.code === 'UNAUTHORIZED');
  assert.throws(() => verifyJwt(t, SECRET, 'access', 1_000_000 + 61_000), (e: AppError) => e.code === 'UNAUTHORIZED');
  assert.ok(verifyJwt(t, SECRET, 'access', 1_000_000 + 59_000));
});

test('jwt rejects alg=none', () => {
  const head = Buffer.from(JSON.stringify({ alg: 'none', typ: 'JWT' })).toString('base64url');
  const body = Buffer.from(JSON.stringify({ sub: 'u1', typ: 'access', exp: 9999999999 })).toString('base64url');
  assert.throws(() => verifyJwt(`${head}.${body}.`, SECRET, 'access'), (e: AppError) => e.code === 'UNAUTHORIZED');
});

test('otp hash depends on secret, phone and code; code is 6 digits', () => {
  const a = otpHash(SECRET, '+911', '123456');
  assert.deepEqual(a, otpHash(SECRET, '+911', '123456'));
  assert.notDeepEqual(a, otpHash(SECRET, '+912', '123456'));
  assert.notDeepEqual(a, otpHash(SECRET, '+911', '123457'));
  assert.notDeepEqual(a, otpHash('c'.repeat(40), '+911', '123456'));
  assert.equal(a.length, 32);
  for (let i = 0; i < 50; i++) assert.match(newOtpCode(), /^[0-9]{6}$/);
});

test('razorpay webhook signature: HMAC-SHA256 of the raw body', () => {
  const body = Buffer.from('{"event":"payment.captured"}');
  const sig = createHmac('sha256', 'whsec').update(body).digest('hex');
  assert.equal(hmacHex('whsec', body), sig);
  assert.equal(verifyRazorpayWebhook(body, sig, 'whsec'), true);
  assert.equal(verifyRazorpayWebhook(body, sig, 'other'), false);
  assert.equal(verifyRazorpayWebhook(Buffer.from('{"event":"payment.captured" }'), sig, 'whsec'), false); // one byte changed
  assert.equal(verifyRazorpayWebhook(body, undefined, 'whsec'), false);
  assert.equal(verifyRazorpayWebhook(body, sig.slice(0, 10), 'whsec'), false);
});

test('refresh token hash is stable and 32 bytes', () => {
  assert.equal(hashToken('x').length, 32);
  assert.deepEqual(hashToken('x'), hashToken('x'));
});
