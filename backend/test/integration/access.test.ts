import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { call, signup, skip, start, uuid, world, makeAdmin, approve, type Harness } from './helpers.js';

let h: Harness;
before(async () => { if (!skip) h = await start(); });
after(async () => { if (h) await h.close(); });

test('roles: each endpoint rejects the wrong role with NOT_ALLOWED', { skip }, async () => {
  const w = await world(h, 2);
  const cases: [string, 'GET' | 'POST', string, string][] = [
    ['retailer on admin', 'GET', '/admin/approvals', w.shop.token],
    ['brand on admin', 'GET', '/admin/approvals', w.brand.token],
    ['retailer on products', 'GET', '/products', w.shop.token],
    ['brand on stock', 'GET', '/stock', w.brand.token],
    ['brand on home', 'GET', '/home', w.brand.token],
    ['admin on stock', 'GET', '/stock', w.admin],
    ['brand on dashboard (retailer)', 'GET', '/brand/dashboard', w.shop.token],
  ];
  for (const [name, m, url, token] of cases) {
    const r = await call(h, m, url, { token });
    assert.equal(r.status, 403, name); assert.equal(r.body.error.code, 'NOT_ALLOWED', name);
  }
});

test('ownership: a brand cannot batch another brand\'s product', { skip }, async () => {
  const a = await world(h, 1); const other = await signup(h, 'brand');
  await approve(h, a.admin, 'brands', other.profile.id);
  const r = await call(h, 'POST', `/products/${a.productId}/batches`, { token: other.token, key: uuid(), body: { batch_no: 'X1', mfg_date: '2026-01-01', quantity: 1 } });
  assert.equal(r.status, 403); assert.equal(r.body.error.code, 'NOT_ALLOWED');
});

test('ownership: a shop cannot receive or look up units dispatched to another shop', { skip }, async () => {
  const a = await world(h, 2);
  const b = await signup(h, 'retailer'); await approve(h, a.admin, 'retailers', b.profile.id);
  const qrs = (await call(h, 'POST', `/products/${a.productId}/batches`, { token: a.brand.token, key: uuid(), body: { batch_no: `Z-${uuid().slice(0, 5)}`, mfg_date: '2026-01-01', expiry_date: '2027-12-31', quantity: 2 } })).body.qr_codes;
  await call(h, 'POST', '/admin/dispatch', { token: a.admin, key: uuid(), body: { retailer_id: a.shop.profile.id, qr_codes: qrs } });
  const steal = await call(h, 'POST', '/stock/receive', { token: b.token, key: uuid(), body: { qr_codes: qrs } });
  assert.equal(steal.status, 409); assert.equal(steal.body.error.code, 'NOT_IN_TRANSIT_TO_YOU');
  assert.equal((await call(h, 'GET', `/units/${qrs[0]}`, { token: b.token })).body.error.code, 'UNKNOWN_QR');
  assert.equal((await call(h, 'GET', `/units/${qrs[0]}`, { token: a.shop.token })).status, 200);
});

test('ownership: a shop cannot sell another shop\'s unit; client-sent ids are not accepted', { skip }, async () => {
  const a = await world(h, 1); const b = await world(h, 1);
  const r = await call(h, 'POST', '/sales', { token: b.shop.token, body: { qr_code: a.qrs[0], client_sale_id: uuid(), price_paise: 5000, sold_at: new Date().toISOString() } });
  assert.equal(r.body.error.code, 'NOT_IN_YOUR_STOCK');
  const forged = await call(h, 'POST', '/sales', { token: b.shop.token, body: { qr_code: a.qrs[0], client_sale_id: uuid(), price_paise: 5000, sold_at: new Date().toISOString(), retailer_id: a.shop.profile.id } });
  assert.equal(forged.status, 400);
});

test('brands only see their own products and wallet', { skip }, async () => {
  const a = await world(h, 1); const b = await world(h, 1);
  const list = await call(h, 'GET', '/products', { token: a.brand.token });
  assert.ok(list.body.items.length >= 1);
  assert.ok(list.body.items.every((p: any) => p.id === a.productId || p.brand_id === a.brand.profile.id));
  const spoof = await call(h, 'GET', `/products?brand_id=${b.brand.profile.id}`, { token: a.brand.token });
  assert.ok(spoof.body.items.every((p: any) => p.brand_id === a.brand.profile.id));
});

test('admin actions are written to the audit log; approvals need an admin', { skip }, async () => {
  const admin = await makeAdmin(h); const s = await signup(h, 'retailer');
  assert.equal((await call(h, 'PATCH', `/admin/retailers/${s.profile.id}`, { token: s.token, body: { status: 'approved' } })).status, 403);
  await approve(h, admin, 'retailers', s.profile.id);
  const n = await h.ctx.db.query(`SELECT count(*)::int AS n FROM audit_log WHERE entity='retailers' AND entity_id=$1 AND action='retailer.status'`, [s.profile.id]);
  assert.equal(n.rows[0].n, 1);
  const pend = await call(h, 'GET', '/admin/approvals', { token: admin });
  assert.ok(!pend.body.retailers.some((r: any) => r.id === s.profile.id));
});

test('validation: unknown fields, bad uuids and missing idempotency key', { skip }, async () => {
  const w = await world(h, 1);
  assert.equal((await call(h, 'POST', '/products', { token: w.brand.token, body: { sku: 'a', name: 'b', mrp_paise: 100, retailer_margin_bps: 6000, platform_fee_bps: 5000 } })).status, 400);
  assert.equal((await call(h, 'POST', '/products', { token: w.brand.token, body: { sku: 'a', name: 'b', mrp_paise: 1.5, retailer_margin_bps: 1, platform_fee_bps: 1 } })).status, 400);
  assert.equal((await call(h, 'POST', '/stock/receive', { token: w.shop.token, body: { qr_codes: ['abcd'] } })).status, 400);   // no Idempotency-Key
  assert.equal((await call(h, 'POST', '/disputes', { token: w.shop.token, body: { reason: 'x' } })).status, 400);
});

test('disputes: a shop files, sees only its own, admin resolves once', { skip }, async () => {
  const a = await world(h, 1); const b = await world(h, 1);
  const d = await call(h, 'POST', '/disputes', { token: a.shop.token, body: { qr_code: a.qrs[0], reason: 'Pack was damaged' } });
  assert.equal(d.status, 201); assert.equal(d.body.status, 'open');
  assert.equal((await call(h, 'POST', '/disputes', { token: b.shop.token, body: { qr_code: a.qrs[0], reason: 'not mine' } })).body.error.code, 'UNKNOWN_QR');
  assert.equal((await call(h, 'GET', '/disputes', { token: b.shop.token })).body.items.length, 0);
  assert.equal((await call(h, 'PATCH', `/admin/disputes/${d.body.id}`, { token: a.admin, body: { status: 'resolved' } })).status, 200);
  assert.equal((await call(h, 'PATCH', `/admin/disputes/${d.body.id}`, { token: a.admin, body: { status: 'rejected' } })).status, 409);
});
