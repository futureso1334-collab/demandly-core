// Dev helper: simulate Razorpay calling the webhook for a mock order.
// Usage: npm run mock-pay -- <order_id> <amount_paise> [payment_id] [event]
import { createHmac } from 'node:crypto';

const [orderId, amount, paymentId = `pay_mock_${Date.now()}`, event = 'payment.captured'] = process.argv.slice(2);
const secret = process.env.RAZORPAY_WEBHOOK_SECRET;
if (!orderId || !amount || !secret) { console.error('usage: RAZORPAY_WEBHOOK_SECRET=... mock-pay <order_id> <amount_paise> [payment_id] [event]'); process.exit(1); }
const body = JSON.stringify({ event, payload: { payment: { entity: { id: paymentId, order_id: orderId, amount: Number(amount), currency: 'INR', status: event === 'payment.failed' ? 'failed' : 'captured' } } } });
const res = await fetch(`${process.env.API_URL ?? 'http://localhost:3000'}/api/v1/webhooks/razorpay`, {
  method: 'POST',
  headers: { 'content-type': 'application/json', 'x-razorpay-signature': createHmac('sha256', secret).update(body).digest('hex'), 'x-razorpay-event-id': `evt_${paymentId}_${event}` },
  body,
});
console.log(res.status, await res.text());
