import test from 'node:test';
import assert from 'node:assert/strict';
import { parsePeriod, tenantScope } from '../../src/agents/shared.js';
import { runStockAdvisor } from '../../src/agents/stock-advisor.js';
import { analyzeWithOpenAI } from '../../src/agents/shared.js';

test('agent period defaults to a bounded 30-day range', () => {
  const p = parsePeriod({});
  assert.ok(Date.parse(p.from) < Date.parse(p.to));
  assert.ok(Date.parse(p.to) - Date.parse(p.from) <= 30 * 86400000 + 1000);
});

test('agent period rejects invalid and reversed dates', () => {
  assert.throws(() => parsePeriod({ from: 'not-a-date' }));
  assert.throws(() => parsePeriod({ from: '2026-02-02T00:00:00Z', to: '2026-02-01T00:00:00Z' }));
});

test('tenant scopes are derived from authenticated principal claims', () => {
  assert.equal(tenantScope({ userId: 'u', role: 'admin' }).id, null);
  assert.match(tenantScope({ userId: 'u', role: 'brand', brandId: 'b' }).sql, /p\.brand_id = \$3/);
  assert.equal(tenantScope({ userId: 'u', role: 'retailer', retailerId: 'r' }).id, 'r');
  assert.throws(() => tenantScope({ userId: 'u', role: 'customer' }));
});


test('stock advisor fails closed when retailer or brand identity is missing', async () => {
  let queried = false;
  const ctx = { db: { query: async () => { queried = true; return { rows: [] }; } } } as any;
  await assert.rejects(() => runStockAdvisor({ ctx, principal: { userId: 'u', role: 'retailer' } as any }, {}), /not linked to a retailer record/);
  await assert.rejects(() => runStockAdvisor({ ctx, principal: { userId: 'u', role: 'brand' } as any }, {}), /not linked to a brand record/);
  assert.equal(queried, false, 'database must not be queried without a tenant identity');
});


test('OpenAI analysis fails closed when the server key is missing', async () => {
  const ctx = { cfg: { openAiApiKey: '' } } as any;
  await assert.rejects(() => analyzeWithOpenAI(ctx, 'test agent', 'analyse', { rows: [{ total: 1 }] }), /OpenAI is not configured/);
});
