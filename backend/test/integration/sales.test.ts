import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { call, skip, start, uuid, world, type Harness } from './helpers.js';

let h: Harness;
before(async () => { if (!skip) h = await start(); });
after(async () => { if (h) await h.close(); });

const sale = (w: Awaited<ReturnType<typeof world>>, qr: string, over: Record<string, unknown> = {}) =>
  call(h, 'POST', '/sales', { token: w.shop.token, body: { qr_code: qr, client_sale_id: uuid(), price_paise: 10000, sold_at: new Date().toISOString(), ...over } });

test('sale splits money and writes wallet entries', { skip }, async () => {
  const w = await world(h, 3, 10000);
  const r = await sale(w, w.qrs[0]);
  assert.equal(r.status, 201);
  assert.equal(r.body.price_paise, 10000);
  assert.equal(r.body.retailer_paise, 2000);                       // 20% margin
  assert.equal(r.body.platform_paise, 500);                        // 5% fee
  assert.equal(r.body.brand_paise, 7500);
  const wallet = await call(h, 'GET', '/wallet', { token: w.shop.token });
  assert.equal(wallet.body.balance_paise, -8000);                  // shop keeps its margin, owes the rest
  const home = await call(h, 'GET', '/home', { token: w.shop.token });
  assert.equal(home.body.today_sales_paise, 10000);
  const stock = await call(h, 'GET', '/stock', { token: w.shop.token });
  assert.equal(stock.body.items[0].units_left, 2);
  const dash = await call(h, 'GET', '/brand/dashboard', { token: w.brand.token });
  assert.equal(dash.body.sold_7d, 1); assert.equal(dash.body.stocked_units, 2);
  assert.equal(dash.body.by_pincode[0].pincode, '500032');
  const bw = await call(h, 'GET', '/wallet', { token: w.brand.token });
  assert.equal(bw.body.balance_paise, 7500);
});

test('offline retry: same client_sale_id returns the same sale and books money once', { skip }, async () => {
  const w = await world(h, 1);
  const id = uuid(); const sold_at = new Date().toISOString();
  const first = await sale(w, w.qrs[0], { client_sale_id: id, sold_at });
  const again = await sale(w, w.qrs[0], { client_sale_id: id, sold_at });
  assert.equal(again.status, 201); assert.equal(again.body.id, first.body.id);
  const entries = await call(h, 'GET', '/wallet', { token: w.shop.token });
  assert.equal(entries.body.entries.length, 1);
});

test('offline retry storm: 15 parallel sends of one sale produce one sale', { skip }, async () => {
  const w = await world(h, 1); const id = uuid(); const sold_at = new Date().toISOString();
  const rs = await Promise.all(Array.from({ length: 15 }, () => sale(w, w.qrs[0], { client_sale_id: id, sold_at })));
  assert.ok(rs.every((r) => r.status === 201 && r.body.id === rs[0].body.id));
  const e = await h.ctx.db.query(`SELECT count(*)::int AS n FROM sales WHERE client_sale_id = $1`, [id]);
  assert.equal(e.rows[0].n, 1);
});

test('two different sale ids racing for one unit: exactly one wins', { skip }, async () => {
  const w = await world(h, 1);
  const rs = await Promise.all(Array.from({ length: 8 }, () => sale(w, w.qrs[0])));
  assert.equal(rs.filter((r) => r.status === 201).length, 1);
  assert.ok(rs.filter((r) => r.status !== 201).every((r) => r.body.error.code === 'ALREADY_SOLD'));
});

test('error codes: ALREADY_SOLD, SALE_ID_REUSED, UNKNOWN_QR, BAD_PRICE, NOT_IN_YOUR_STOCK', { skip }, async () => {
  const w = await world(h, 3, 10000);
  const id = uuid();
  assert.equal((await sale(w, w.qrs[0], { client_sale_id: id })).status, 201);
  assert.equal((await sale(w, w.qrs[0])).body.error.code, 'ALREADY_SOLD');
  assert.equal((await sale(w, w.qrs[1], { client_sale_id: id })).body.error.code, 'SALE_ID_REUSED');
  assert.equal((await sale(w, 'DM' + 'f'.repeat(32))).body.error.code, 'UNKNOWN_QR');
  assert.equal((await sale(w, w.qrs[1], { price_paise: 10001 })).body.error.code, 'BAD_PRICE');        // above MRP
  assert.equal((await sale(w, w.qrs[1], { price_paise: 0 })).status, 400);
  const w2 = await world(h, 1);
  assert.equal((await sale(w, w2.qrs[0])).body.error.code, 'NOT_IN_YOUR_STOCK');
});

test('unapproved shop cannot sell', { skip }, async () => {
  const w = await world(h, 1);
  await call(h, 'PATCH', `/admin/retailers/${w.shop.profile.id}`, { token: w.admin, body: { status: 'suspended' } });
  const r = await sale(w, w.qrs[0]);
  assert.equal(r.body.error.code, 'RETAILER_NOT_APPROVED');
});

test('device clock is not trusted: future and ancient sold_at are rejected', { skip }, async () => {
  const w = await world(h, 2);
  assert.equal((await sale(w, w.qrs[0], { sold_at: new Date(Date.now() + 3600_000).toISOString() })).status, 400);
  assert.equal((await sale(w, w.qrs[0], { sold_at: new Date(Date.now() - 90 * 864e5).toISOString() })).status, 400);
  assert.equal((await sale(w, w.qrs[0], { sold_at: 'yesterday' })).status, 400);
  assert.equal((await sale(w, w.qrs[0], { sold_at: new Date(Date.now() - 3600_000).toISOString() })).status, 201);   // an hour offline is fine
});

test('repeated unknown scans raise a fraud flag', { skip }, async () => {
  const w = await world(h, 1);
  for (let i = 0; i < 5; i++) await sale(w, 'DM' + String(i).repeat(32).slice(0, 32));
  const f = await h.ctx.db.query(`SELECT kind FROM fraud_flags WHERE retailer_id = $1`, [w.shop.profile.id]);
  assert.ok(f.rows.some((x: any) => x.kind === 'repeated_invalid_scans'));
});

test('dispatch and receive are retry-safe; a reused request id with other data is refused', { skip }, async () => {
  const w = await world(h, 2);
  const mk = async (n: number) => (await call(h, 'POST', `/products/${w.productId}/batches`, { token: w.brand.token, key: uuid(), body: { batch_no: `R-${uuid().slice(0, 6)}`, mfg_date: '2026-01-01', expiry_date: '2027-12-31', quantity: n } })).body.qr_codes as string[];
  const qrs = await mk(3); const key = uuid();
  const d1 = await call(h, 'POST', '/admin/dispatch', { token: w.admin, key, body: { retailer_id: w.shop.profile.id, qr_codes: qrs } });
  const d2 = await call(h, 'POST', '/admin/dispatch', { token: w.admin, key, body: { retailer_id: w.shop.profile.id, qr_codes: [...qrs].reverse() } });
  assert.equal(d1.status, 200); assert.deepEqual(d2.body, d1.body);
  assert.equal((await call(h, 'POST', '/admin/dispatch', { token: w.admin, key, body: { retailer_id: w.shop.profile.id, qr_codes: qrs.slice(1) } })).body.error.code, 'REQUEST_ID_REUSED');
  const rk = uuid();
  const r1 = await call(h, 'POST', '/stock/receive', { token: w.shop.token, key: rk, body: { qr_codes: qrs } });
  const r2 = await call(h, 'POST', '/stock/receive', { token: w.shop.token, key: rk, body: { qr_codes: qrs } });
  assert.equal(r1.status, 200); assert.deepEqual(r2.body, r1.body);
  assert.equal((await call(h, 'POST', '/stock/receive', { token: w.shop.token, key: uuid(), body: { qr_codes: qrs } })).body.error.code, 'NOT_IN_TRANSIT_TO_YOU');
});

test('expired stock cannot be dispatched; brand batch retry returns the same codes', { skip }, async () => {
  const w = await world(h, 1);
  const body = { batch_no: `E-${uuid().slice(0, 6)}`, mfg_date: '2025-01-01', expiry_date: '2026-01-02', quantity: 2 };
  const key = uuid();
  const b1 = await call(h, 'POST', `/products/${w.productId}/batches`, { token: w.brand.token, key, body });
  const b2 = await call(h, 'POST', `/products/${w.productId}/batches`, { token: w.brand.token, key, body });
  assert.deepEqual(b2.body, b1.body);
  const d = await call(h, 'POST', '/admin/dispatch', { token: w.admin, key: uuid(), body: { retailer_id: w.shop.profile.id, qr_codes: b1.body.qr_codes } });
  assert.equal(d.body.error.code, 'EXPIRED');
});
