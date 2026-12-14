import { test } from 'node:test';
import assert from 'node:assert/strict';
import { FraudMonitor } from '../../src/fraud.js';
import type { Db } from '../../src/db.js';

function fakeDb(saleCount = 0) {
  const inserts: unknown[][] = [];
  let scans = 0;
  const db = {
    async query(text: string, params: unknown[] = []) {
      if (text.includes('record_scan_failure')) return { rows: [{ n: ++scans }], rowCount: 1 };
      if (text.includes('INSERT INTO fraud_flags')) { inserts.push(params); return { rows: [], rowCount: 1 }; }
      if (text.includes('FROM sales')) return { rows: [{ n: saleCount }], rowCount: 1 };
      return { rows: [], rowCount: 0 };
    },
  } as unknown as Db;
  return { db, inserts };
}

test('repeated invalid scans raise a flag at the threshold only', async () => {
  const { db, inserts } = fakeDb();
  const f = new FraudMonitor(db);
  const t = 1_000_000;
  for (let i = 0; i < 4; i++) assert.equal(await f.scanFailed('r1', t + i), false);
  assert.equal(inserts.length, 0);
  assert.equal(await f.scanFailed('r1', t + 5), true);
  assert.deepEqual(inserts[0], ['r1', null, 'repeated_invalid_scans']);
});

test('failed-scan threshold is delegated to the durable database counter', async () => {
  const { db, inserts } = fakeDb();
  const f = new FraudMonitor(db);
  for (let i = 0; i < 4; i++) assert.equal(await f.scanFailed('r1', i), false);
  assert.equal(await f.scanFailed('r1', 5), true);
  assert.equal(inserts.length, 1);
});

test('price far below MRP and sale bursts are flagged', async () => {
  let r = fakeDb(0);
  await new FraudMonitor(r.db).afterSale('r1', 'u1', 100, 1000);
  assert.deepEqual(r.inserts, [['r1', 'u1', 'price_far_below_mrp']]);
  r = fakeDb(0);
  await new FraudMonitor(r.db).afterSale('r1', 'u1', 900, 1000);
  assert.equal(r.inserts.length, 0);
  r = fakeDb(30);
  await new FraudMonitor(r.db).afterSale('r1', 'u1', 900, 1000);
  assert.deepEqual(r.inserts, [['r1', 'u1', 'sale_velocity']]);
});
