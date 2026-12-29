import test from 'node:test';
import assert from 'node:assert/strict';
import { loadConfig } from '../../src/config.js';
import { buildApp } from '../../src/app.js';
import type { Db } from '../../src/db.js';

test('API app starts with no SMS, JWT, OTP, Google or Resend environment variables', async () => {
  const cfg = loadConfig({
    NODE_ENV: 'production', DATABASE_URL: 'postgres://unused/demandly',
    RAZORPAY_MODE: 'mock', ALLOW_MOCK_PAYMENTS: 'true', RAZORPAY_WEBHOOK_SECRET: 'test-webhook-secret',
    WEBHOOK_ENCRYPTION_KEY: Buffer.alloc(32, 9).toString('base64'),
    CORS_ORIGINS: 'https://demandly-core.vercel.app',
  });
  const db = {
    query: async () => ({ rows: [{ ok: 1 }], rowCount: 1 }),
    tx: async (fn: any) => fn({ query: async () => ({ rows: [], rowCount: 0 }) }),
    close: async () => {},
  } as unknown as Db;
  const { app } = await buildApp({ cfg, db });
  try {
    await app.listen({ host: '127.0.0.1', port: 0 });
    const health = await app.inject({ method: 'GET', url: '/health' });
    assert.equal(health.statusCode, 200);
    assert.equal(health.body, 'Okay true');
    const google = await app.inject({ method: 'POST', url: '/api/v1/auth/google', payload: { code: 'authorization-code', redirect_uri: 'https://app.example.com/callback', state: 's'.repeat(40) } });
    assert.equal(google.statusCode, 503);
    assert.equal(JSON.parse(google.body).error.message, 'Google login not configured yet.');
  } finally { await app.close(); }
});
