import type { Config } from './config.js';
import type { Db } from './db.js';
import type { SmsAdapter } from './adapters/sms.js';
import type { PaymentGateway } from './adapters/razorpay.js';
import type { FraudMonitor } from './fraud.js';
import type { makeAuth } from './auth.js';

export interface Ctx {
  cfg: Config;
  db: Db;
  sms: SmsAdapter;
  gateway: PaymentGateway;
  fraud: FraudMonitor;
  auth: ReturnType<typeof makeAuth>;
  log: { info(m: string): void; warn(m: string): void; error(m: unknown): void };
}
