import { randomUUID } from 'node:crypto';
import type { Config } from '../config.js';
import { AppError } from '../errors.js';

export interface GatewayOrder { order_id: string }
export interface PaymentGateway {
  createOrder(o: { amount_paise: number; currency: string; receipt: string }): Promise<GatewayOrder>;
  refund(paymentId: string, amountPaise: number): Promise<{ refund_id: string }>;
  /** Hosted page that opens the checkout for this order. */
  paymentUrl(settlementId: string): string;
  checkoutKeyId(): string;
}

export class MockRazorpay implements PaymentGateway {
  orders: { order_id: string; amount_paise: number; receipt: string }[] = [];
  refunds: { payment_id: string; amount_paise: number }[] = [];
  constructor(private cfg: Config) {}
  async createOrder(o: { amount_paise: number; currency: string; receipt: string }) {
    const order_id = `order_mock_${randomUUID().replace(/-/g, '').slice(0, 14)}`;
    this.orders.push({ order_id, amount_paise: o.amount_paise, receipt: o.receipt });
    return { order_id };
  }
  async refund(paymentId: string, amountPaise: number) {
    this.refunds.push({ payment_id: paymentId, amount_paise: amountPaise });
    return { refund_id: `rfnd_mock_${randomUUID().replace(/-/g, '').slice(0, 14)}` };
  }
  paymentUrl(id: string) { return `${this.cfg.publicBaseUrl}/pay/${id}`; }
  checkoutKeyId() { return this.cfg.razorpayKeyId; }
}

/** Razorpay REST (Orders and Refunds APIs). Use test-mode keys until go-live. Not exercised in this environment. */
export class LiveRazorpay implements PaymentGateway {
  constructor(private cfg: Config) {}
  private async call(path: string, body: unknown, idemKey?: string) {
    const auth = Buffer.from(`${this.cfg.razorpayKeyId}:${this.cfg.razorpayKeySecret}`).toString('base64');
    const res = await fetch(`https://api.razorpay.com/v1${path}`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Basic ${auth}`, ...(idemKey ? { 'X-Refund-Idempotency': idemKey } : {}) },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(10000),
    });
    if (!res.ok) throw new AppError('INTERNAL', `Payment gateway error (${res.status}).`, 502);
    return (await res.json()) as Record<string, any>;
  }
  async createOrder(o: { amount_paise: number; currency: string; receipt: string }) {
    const r = await this.call('/orders', { amount: o.amount_paise, currency: o.currency, receipt: o.receipt });
    return { order_id: String(r.id) };
  }
  async refund(paymentId: string, amountPaise: number) {
    const r = await this.call(`/payments/${encodeURIComponent(paymentId)}/refund`, { amount: amountPaise }, `refund-${paymentId}`);
    return { refund_id: String(r.id) };
  }
  paymentUrl(id: string) { return `${this.cfg.publicBaseUrl}/pay/${id}`; }
  checkoutKeyId() { return this.cfg.razorpayKeyId; }
}

export const createGateway = (cfg: Config): PaymentGateway =>
  cfg.razorpayMode === 'live' ? new LiveRazorpay(cfg) : new MockRazorpay(cfg);
