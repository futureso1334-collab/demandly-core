import test from 'node:test';
import assert from 'node:assert/strict';
import { buildReport } from '../../src/agents/report-agent.js';

function fakeContext() {
  const queries: { sql: string; params: unknown[] }[] = [];
  const ctx: any = {
    cfg: { openAiApiKey: '' },
    log: { info() {}, warn() {}, error() {} },
    db: {
      async query(sql: string, params: unknown[] = []) {
        queries.push({ sql, params });
        if (sql.includes('FROM sales s')) {
          if (sql.includes('count(*)::int AS sales_count')) return { rows: [{ sales_count: 0, gross_paise: 0, retailer_paise: 0, platform_paise: 0, brand_paise: 0, active_retailers: 0 }], rowCount: 1 };
          return { rows: [], rowCount: 0 };
        }
        if (sql.includes('WITH stock AS')) return { rows: [], rowCount: 0 };
        throw new Error(`Unexpected SQL in isolation test: ${sql}`);
      },
    },
  };
  return { ctx, queries };
}

test('brand report SQL remains isolated to its own brand id (Brand A vs Brand B)', async () => {
  const a = fakeContext();
  const b = fakeContext();
  const period = { from: '2026-12-01T00:00:00.000Z', to: '2026-12-02T00:00:00.000Z' };
  await buildReport({ ctx: a.ctx, principal: { userId: 'owner-a', role: 'brand', brandId: 'brand-a' } }, period);
  await buildReport({ ctx: b.ctx, principal: { userId: 'owner-b', role: 'brand', brandId: 'brand-b' } }, period);

  for (const [tenant, run] of [['brand-a', a], ['brand-b', b]] as const) {
    const sales = run.queries.filter(q => q.sql.includes('FROM sales s') && q.params.length === 3);
    const stock = run.queries.find(q => q.sql.includes('WITH stock AS'));
    assert.ok(sales.length >= 1);
    assert.ok(sales.every(q => q.sql.includes('p.brand_id = $3') && q.params[2] === tenant));
    assert.ok(stock);
    assert.equal(stock.params[1], tenant);
    assert.ok(!sales.some(q => q.params.includes(tenant === 'brand-a' ? 'brand-b' : 'brand-a')));
  }
});
