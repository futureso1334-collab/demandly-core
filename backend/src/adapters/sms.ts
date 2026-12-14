import type { Config } from '../config.js';
import { AppError } from '../errors.js';

export interface SmsAdapter { send(phone: string, text: string): Promise<void> }

/** Dev mock: logs and keeps messages in memory so tests can read the code. */
export class MockSms implements SmsAdapter {
  sent: { phone: string; text: string }[] = [];
  constructor(private log: (msg: string) => void = () => {}) {}
  async send(phone: string, text: string) { this.sent.push({ phone, text }); this.log(`[mock-sms] ${phone}: ${text}`); }
}

/** Generic HTTP provider: POST {to, message} with a bearer token. Point it at your gateway. */
export class HttpSms implements SmsAdapter {
  constructor(private url: string, private token: string) {}
  async send(phone: string, text: string) {
    const res = await fetch(this.url, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${this.token}` },
      body: JSON.stringify({ to: phone, message: text }),
      signal: AbortSignal.timeout(8000),
    });
    if (!res.ok) throw new AppError('INTERNAL', 'Could not send the SMS.', 502);
  }
}

export function createSms(cfg: Config, log: (m: string) => void): SmsAdapter {
  return cfg.smsProvider === 'http' ? new HttpSms(cfg.smsHttpUrl, cfg.smsHttpToken) : new MockSms(log);
}
