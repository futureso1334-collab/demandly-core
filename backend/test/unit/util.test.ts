import { test } from 'node:test';
import assert from 'node:assert/strict';
import { canonicalQrs, checkSoldAt, decodeCursor, encodeCursor, requestId } from '../../src/util.js';
import { AppError, mapDbError, STATUS } from '../../src/errors.js';
import { loadConfig } from '../../src/config.js';

test('sold_at: accepts recent, rejects future / old / garbage', () => {
  const now = Date.parse('2026-12-10T10:00:00Z');
  assert.equal(checkSoldAt('2026-12-10T09:59:00Z', now, 300, 30), '2026-12-10T09:59:00.000Z');
  assert.equal(checkSoldAt('2026-12-10T10:04:00Z', now, 300, 30), '2026-12-10T10:04:00.000Z');   // 4 min ahead: clock skew allowed
  for (const bad of ['2026-12-10T10:06:00Z', '2026-11-01T00:00:00Z', 'not-a-date']) {
    assert.throws(() => checkSoldAt(bad, now, 300, 30), (e: AppError) => e.code === 'BAD_REQUEST');
  }
});

test('request id header must be a UUID', () => {
  const id = '3f6c9a52-6f1d-4b0e-9d3a-0c5f7a1e2b44';
  assert.equal(requestId({ 'idempotency-key': id.toUpperCase() }), id);
  assert.throws(() => requestId({}), (e: AppError) => e.code === 'BAD_REQUEST');
  assert.throws(() => requestId({ 'idempotency-key': 'abc' }), (e: AppError) => e.code === 'BAD_REQUEST');
});

test('qr list is sorted and de-duplicated so retries send identical arguments', () => {
  assert.deepEqual(canonicalQrs(['b', 'a', 'b']), ['a', 'b']);
  assert.deepEqual(canonicalQrs(['a', 'b']), canonicalQrs(['b', 'a', 'a']));
});

test('cursor round trip and bad cursor', () => {
  assert.deepEqual(decodeCursor(encodeCursor({ id: 5 })), { id: 5 });
  assert.equal(decodeCursor(undefined), null);
  assert.throws(() => decodeCursor('%%%not-json'), (e: AppError) => e.code === 'BAD_REQUEST');
});

test('database errors map to contract codes and statuses', () => {
  const e = mapDbError({ code: 'P0001', message: 'ALREADY_SOLD' })!;
  assert.equal(e.code, 'ALREADY_SOLD'); assert.equal(e.status, 409);
  assert.equal(mapDbError({ code: 'P0001', message: 'NOT_IN_YOUR_STOCK' })!.status, 409);
  assert.equal(mapDbError({ code: 'P0001', message: 'UNKNOWN_QR' })!.status, 404);
  assert.equal(mapDbError({ code: 'P0001', message: 'DUPLICATE_PAYMENT' })!.code, 'DUPLICATE_PAYMENT');
  assert.equal(mapDbError({ code: '23505' })!.status, 409);
  assert.equal(mapDbError({ code: '23514' })!.code, 'BAD_REQUEST');
  assert.equal(mapDbError({ code: 'P0001', message: 'something internal' }), null);   // unknown: becomes a 500, never leaked
  assert.equal(mapDbError({ code: '42501' }), null);
});

test('every contract error code has an HTTP status', () => {
  const phase1 = 'UNKNOWN_QR SALE_ID_REUSED ALREADY_SOLD NOT_IN_YOUR_STOCK RETAILER_NOT_APPROVED EXPIRED BAD_PRICE'.split(' ');
  const added = ('BAD_REQUEST REQUEST_ID_REUSED OTP_RATE_LIMIT NOT_ALLOWED NOT_AVAILABLE NOT_IN_TRANSIT_TO_YOU UNIT_RESERVED STOCK_LIMIT CAPACITY_EXCEEDED ' +
    'RESTOCK_NOT_ALLOWED DONATE_NOT_ALLOWED OUT_OF_STOCK ORDER_CHANGED BAD_PROOF BUNDLE_MISMATCH UNKNOWN_SALE ALREADY_REVERSED BAD_AMOUNT UNKNOWN_SETTLEMENT ' +
    'AMOUNT_MISMATCH DUPLICATE_PAYMENT CAP_EXCEEDED FEATURE_DISABLED').split(' ');
  for (const c of [...phase1, ...added]) assert.ok(STATUS[c], c);
});

const base = { DATABASE_URL: 'postgres://x', OPENAI_API_KEY: 'sk-test-only-not-a-real-key', JWT_SECRET: 'j'.repeat(40), OTP_SECRET: 'o'.repeat(40), RAZORPAY_KEY_ID: 'k', RAZORPAY_KEY_SECRET: 's', RAZORPAY_WEBHOOK_SECRET: 'w', WEBHOOK_ENCRYPTION_KEY: Buffer.alloc(32).toString('base64'), CORS_ORIGINS: 'https://demandly-core.vercel.app' };

test('config: required secrets, no dev shortcuts in production', () => {
  assert.equal(loadConfig(base).port, 3000);
  assert.throws(() => loadConfig({ ...base, JWT_SECRET: undefined }), /JWT_SECRET/);
  assert.throws(() => loadConfig({ ...base, JWT_SECRET: 'short' }), /32/);
  assert.throws(() => loadConfig({ ...base, OTP_SECRET: base.JWT_SECRET }), /differ/);
  assert.throws(() => loadConfig({ ...base, NODE_ENV: 'production' }), /SMS_PROVIDER/);
  assert.throws(() => loadConfig({ ...base, NODE_ENV: 'production', SMS_PROVIDER: 'http', SMS_HTTP_URL: 'u', SMS_HTTP_TOKEN: 't' }), /RAZORPAY_MODE/);
  assert.throws(() => loadConfig({ ...base, NODE_ENV: 'production', SMS_PROVIDER: 'http', SMS_HTTP_URL: 'u', SMS_HTTP_TOKEN: 't', RAZORPAY_MODE: 'live', DEV_FIXED_OTP: '123456' }), /DEV_FIXED_OTP/);
  assert.ok(loadConfig({ ...base, NODE_ENV: 'production', SMS_PROVIDER: 'http', SMS_HTTP_URL: 'u', SMS_HTTP_TOKEN: 't', RAZORPAY_MODE: 'live' }));
});
