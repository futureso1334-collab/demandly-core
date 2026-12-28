import { createHash, randomUUID } from 'node:crypto';
import type { FastifyInstance } from 'fastify';
import type { Ctx } from '../context.js';
import { AppError, mapDbError } from '../errors.js';
import { verifyRazorpayWebhook } from '../crypto.js';
import { audit } from '../audit.js';
import { drainOutbox, enqueue } from '../outbox.js';

const EXPECTED_FAILURES = new Set(['DUPLICATE_PAYMENT', 'AMOUNT_MISMATCH', 'UNKNOWN_SETTLEMENT', 'UNKNOWN_ORDER_PAYMENT']);

export async function webhookRoutes(app: FastifyInstance, ctx: Ctx) {
  app.post('/webhooks/razorpay', async (req, reply) => {
    if (ctx.cfg.razorpayMode !== 'live' && !ctx.cfg.allowMockPayments) {
      throw new AppError('INTERNAL', 'Razorpay webhooks are disabled in mock mode.', 503);
    }
    const raw = req.rawBody;
    const sig = req.headers['x-razorpay-signature'];
    if (!raw || !verifyRazorpayWebhook(raw, typeof sig === 'string' ? sig : undefined, ctx.cfg.razorpayWebhookSecret)) {
      throw new AppError('INVALID_SIGNATURE', 'Signature check failed.');
    }
    const evt = req.body as any;
    const eventId = (typeof req.headers['x-razorpay-event-id'] === 'string' && req.headers['x-razorpay-event-id'])
      || createHash('sha256').update(raw).digest('hex');
    const type: string = evt?.event ?? '';
    const pay = evt?.payload?.payment?.entity;

    const apply = async (c: import('../db.js').Queryable) => {
      if (!['payment.captured', 'order.paid', 'payment.failed'].includes(type) || !pay?.order_id || !pay?.id) return 'ignored';
      const success = type !== 'payment.failed';
      const orderPayment = await c.query<{
        id: string; order_id: string; currency_code: string; amount_paise: number;
        status: string; provider_payment_id: string | null;
      }>(
        `SELECT id,order_id,currency_code,amount_paise,status,provider_payment_id
           FROM order_payments WHERE provider_order_id=$1 FOR UPDATE`, [pay.order_id],
      );
      if (orderPayment.rows[0]) {
        const p = orderPayment.rows[0];
        if (String(pay.currency ?? '').toUpperCase() !== p.currency_code || Number(pay.amount) !== Number(p.amount_paise)) {
          throw new AppError('AMOUNT_MISMATCH', 'Order payment amount or currency differs.');
        }
        if (success) {
          if (p.status === 'captured') {
            if (p.provider_payment_id === String(pay.id)) return 'confirmed';
            throw new AppError('DUPLICATE_PAYMENT', 'A second payment was captured for this order.');
          }
          if (p.status !== 'pending') throw new AppError('DUPLICATE_PAYMENT', 'Payment arrived after the order was cancelled.');
          await c.query(
            `UPDATE order_payments SET status='captured',provider_payment_id=$2,captured_at=now(),updated_at=now() WHERE id=$1`,
            [p.id,String(pay.id)],
          );
          return 'confirmed';
        }
        if (p.status === 'pending') {
          await c.query(`UPDATE order_payments SET status='failed',failure_code='RAZORPAY_PAYMENT_FAILED',updated_at=now() WHERE id=$1`, [p.id]);
          await c.query('SELECT cancel_order($1,$2)', [randomUUID(),p.order_id]);
          await c.query(`UPDATE order_fulfillment SET status='cancelled',updated_at=now() WHERE order_id=$1`, [p.order_id]);
          await c.query(
            `INSERT INTO order_fulfillment_events(order_id,actor_user_id,from_status,to_status,note)
             SELECT $1,customer_user_id,'awaiting_payment','cancelled','Payment failed' FROM orders WHERE id=$1`,
            [p.order_id],
          );
        }
        return 'failed';
      }
      const s = await c.query<{ id: string; currency_code: string }>('SELECT id, currency_code FROM settlements WHERE gateway_ref = $1', [pay.order_id]);
      if (!s.rows[0]) throw new AppError('UNKNOWN_SETTLEMENT', 'No settlement or customer order matches this Razorpay order.');
      if (success && String(pay.currency ?? '').toUpperCase() !== s.rows[0].currency_code) throw new AppError('AMOUNT_MISMATCH', 'Currency differs.');
      // Signature already verified above: only now do we touch settlement money.
      await c.query('SELECT confirm_settlement($1,$2,$3,$4)', [s.rows[0].id, String(pay.id), Number(pay.amount), success]);
      return success ? 'confirmed' : 'failed';
    };

    try {
      const result = await ctx.db.tx(async (c) => {
        const ins = await c.query(`INSERT INTO webhook_inbox (provider, event_id, payload) VALUES ('razorpay',$1,$2) ON CONFLICT DO NOTHING RETURNING 1`, [eventId, JSON.stringify(evt)]);
        if (!ins.rows[0]) return 'duplicate';             // already handled: a repeated delivery changes nothing
        const out = await apply(c);
        await c.query(`UPDATE webhook_inbox SET processed_at = now() WHERE provider='razorpay' AND event_id=$1`, [eventId]);
        return out;
      });
      return { ok: true, result };
    } catch (e) {
      const code = mapDbError(e)?.code ?? '';
      if (!EXPECTED_FAILURES.has(code)) throw e;      // anything else is transient: 5xx so Razorpay retries
      // The business rule failed, so the whole transaction rolled back. Record the event as handled and leave a trail.
      await ctx.db.tx(async (c) => {
        await c.query(`INSERT INTO webhook_inbox (provider, event_id, payload, processed_at) VALUES ('razorpay',$1,$2, now()) ON CONFLICT DO NOTHING`, [eventId, JSON.stringify(evt)]);
        await audit(c, null, `webhook.${code.toLowerCase()}`, 'payments', String(pay?.id ?? eventId), { order_id: pay?.order_id, amount: pay?.amount, event: type });
        // A second real charge must be refunded.
        if (code === 'DUPLICATE_PAYMENT') await enqueue(c, 'razorpay_refund', `refund:${pay.id}`, { payment_id: pay.id, amount_paise: Number(pay.amount) });
      });
      if (code === 'DUPLICATE_PAYMENT') void drainOutbox({ db: ctx.db, gateway: ctx.gateway, log: (m) => ctx.log.warn(m) }).catch(() => {});
      return { ok: true, result: code.toLowerCase() };
    }
  });
}
