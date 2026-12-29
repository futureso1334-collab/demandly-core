import type { Config } from './config.js';
import type { Db } from './db.js';
import type { PaymentGateway } from './adapters/razorpay.js';
import type { FraudMonitor } from './fraud.js';
import type { makeAuth } from './auth.js';
import type { OtpDeliveryProvider, OAuthIdentityProvider } from './auth/providers.js';

export interface Ctx {
  cfg: Config;
  db: Db;
  gateway: PaymentGateway;
  fraud: FraudMonitor;
  auth: ReturnType<typeof makeAuth>;
  emailOtp: OtpDeliveryProvider | null;
  googleOAuth: OAuthIdentityProvider | null;
  log: { info(m: string): void; warn(m: string): void; error(m: unknown): void };
}
