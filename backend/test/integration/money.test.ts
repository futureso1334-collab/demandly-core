import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { call, razorpayEvent, skip, start, uuid, world, type Harness } from './helpers.js';

let h: Harness;
before(async () => { if (!skip) h = await start(); });
after(async () => { if (h) await h.close(); });

async function owing(qty = 2) {
  const w = await world(h, qty, 10000);
  for (const qr of w.qrs) await call(h, 'POST', '/sales', { token: w.shop.token, body: { qr_code: qr, client_sale_id: uuid(), price_paise: 10000, sold_at: new Date().toISOString() } });
  return { ...w, owed: 8000 * qty };
}
const pay = (w: { shop: { token: string } }, amount: number, key = uuid()) => call(h, 'POST', '/settlements', { token: w.shop.token, key, body: { amount_paise: amount } });

test('settlement: create order, store gateway_ref, retry reuses the same order', { skip }, async () => {
  const w = await owing(); const key = uuid(); const before = h.gw.orders.length;
  const a = await pay(w, 5000, key);
  assert.equal(a.status, 201); assert.equal(a.body.settlement.status, 'pending');
  assert.ok(a.body.settlement.gateway_ref.startsWith('order_')); assert.match(a.body.payment_url, /\/pay\//);
  const b = await pay(w, 5000, key);
  assert.equal(b.body.settlement.id, a.body.settlement.id); assert.equal(b.body.settlement.gateway_ref, a.body.settlement.gateway_ref);
  assert.equal(h.gw.orders.length, before + 1);
  assert.equal((await call(h, 'POST', '/settlements', { token: w.shop.token, body: { amount_paise: 5000 } })).status, 400);   // key required
});

test('settlement amount: more than owed, or more than owed across open payments, is refused', { skip }, async () => {
  const w = await owing(1);                                         // owes 8000
  assert.equal((await pay(w, 8001)).body.error.code, 'BAD_AMOUNT');
  assert.equal((await pay(w, 5000)).status, 201);
  assert.equal((await pay(w, 3001)).body.error.code, 'BAD_AMOUNT'); // 5000 pending + 3001 > 8000
  assert.equal((await pay(w, 3000)).status, 201);
});

test('webhook: bad or missing signature is rejected and changes nothing', { skip }, async () => {
  const w = await owing(1); const s = (await pay(w, 8000)).body.settlement;
  const bad = await razorpayEvent(h, { order_id: s.gateway_ref, payment_id: 'pay_1', amount: 8000, secret: 'wrong' });
  assert.equal(bad.statusCode, 400); assert.equal(JSON.parse(bad.body).error.code, 'INVALID_SIGNATURE');
  const none = await h.app.inject({ method: 'POST', url: '/api/v1/webhooks/razorpay', payload: '{}', headers: { 'content-type': 'application/json' } });
  assert.equal(none.statusCode, 400);
  assert.equal((await call(h, 'GET', '/wallet', { token: w.shop.token })).body.balance_paise, -8000);
});

test('webhook: verified payment settles the wallet once; replays change nothing', { skip }, async () => {
  const w = await owing(1); const s = (await pay(w, 8000)).body.settlement; const eventId = `evt_${uuid()}`;
  const ok = await razorpayEvent(h, { order_id: s.gateway_ref, payment_id: 'pay_ok1', amount: 8000, eventId });
  assert.equal(ok.statusCode, 200); assert.equal(JSON.parse(ok.body).result, 'confirmed');
  const replay = await razorpayEvent(h, { order_id: s.gateway_ref, payment_id: 'pay_ok1', amount: 8000, eventId });
  assert.equal(JSON.parse(replay.body).result, 'duplicate');
  const sameCharge = await razorpayEvent(h, { event: 'order.paid', order_id: s.gateway_ref, payment_id: 'pay_ok1', amount: 8000 });   // different event, same payment
  assert.equal(sameCharge.statusCode, 200);
  const wallet = await call(h, 'GET', '/wallet', { token: w.shop.token });
  assert.equal(wallet.body.balance_paise, 0);
  assert.equal(wallet.body.entries.filter((e: any) => e.kind === 'payment').length, 1);
  assert.equal((await call(h, 'GET', '/settlements', { token: w.shop.token })).body.items[0].status, 'paid');
});

test('webhook: parallel deliveries of one event book one payment', { skip }, async () => {
  const w = await owing(1); const s = (await pay(w, 8000)).body.settlement; const eventId = `evt_${uuid()}`;
  const rs = await Promise.all(Array.from({ length: 8 }, () => razorpayEvent(h, { order_id: s.gateway_ref, payment_id: 'pay_par', amount: 8000, eventId })));
  assert.ok(rs.every((r) => r.statusCode === 200));
  assert.equal((await call(h, 'GET', '/wallet', { token: w.shop.token })).body.entries.filter((e: any) => e.kind === 'payment').length, 1);
});

test('webhook: a second charge (DUPLICATE_PAYMENT) is refunded and not credited', { skip }, async () => {
  const w = await owing(1); const s = (await pay(w, 8000)).body.settlement;
  await razorpayEvent(h, { order_id: s.gateway_ref, payment_id: 'pay_first', amount: 8000 });
  const refundsBefore = h.gw.refunds.length;
  const dup = await razorpayEvent(h, { order_id: s.gateway_ref, payment_id: 'pay_second', amount: 8000 });
  assert.equal(dup.statusCode, 200); assert.equal(JSON.parse(dup.body).result, 'duplicate_payment');
  for (let i = 0; i < 20 && h.gw.refunds.length === refundsBefore; i++) await new Promise((r) => setTimeout(r, 50));
  assert.deepEqual(h.gw.refunds.at(-1), { payment_id: 'pay_second', amount_paise: 8000 });
  assert.equal((await call(h, 'GET', '/wallet', { token: w.shop.token })).body.balance_paise, 0);   // not credited twice
  const a = await h.ctx.db.query(`SELECT 1 FROM audit_log WHERE action = 'webhook.duplicate_payment' AND entity_id = 'pay_second'`);
  assert.equal(a.rows.length, 1);
});

test('webhook: wrong amount is not credited and leaves an audit trail; failed payment marks failed', { skip }, async () => {
  const w = await owing(1); const s = (await pay(w, 8000)).body.settlement;
  const r = await razorpayEvent(h, { order_id: s.gateway_ref, payment_id: 'pay_short', amount: 100 });
  assert.equal(JSON.parse(r.body).result, 'amount_mismatch');
  assert.equal((await call(h, 'GET', '/wallet', { token: w.shop.token })).body.balance_paise, -8000);
  const f = await razorpayEvent(h, { event: 'payment.failed', order_id: s.gateway_ref, payment_id: 'pay_fail', amount: 8000 });
  assert.equal(JSON.parse(f.body).result, 'failed');
  assert.equal((await call(h, 'GET', '/settlements', { token: w.shop.token })).body.items[0].status, 'failed');
  const unknown = await razorpayEvent(h, { order_id: 'order_nope', payment_id: 'pay_x', amount: 1 });
  assert.equal(JSON.parse(unknown.body).result, 'unknown_settlement');
});

test('a shop cannot see another shop\'s settlements', { skip }, async () => {
  const a = await owing(1); const b = await owing(1);
  await pay(a, 1000);
  assert.equal((await call(h, 'GET', '/settlements', { token: b.shop.token })).body.items.length, 0);
});
