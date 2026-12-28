import type { Config } from '../config.js';
import { AppError } from '../errors.js';

export interface SmsAdapter {
  send(phone: string, otp: string): Promise<void>;
  verify(phone: string, otp: string): Promise<boolean>;
}

/** Test-only transport; production never accepts a fixed OTP. */
export class MockSms implements SmsAdapter {
  sent: { phone: string; text: string }[] = [];
  constructor(private log: (msg: string) => void = () => {}) {}
  async send(phone: string, otp: string) {
    const text = `Your Demandly code is ${otp}. It expires in 5 minutes.`;
    this.sent.push({ phone, text });
    this.log(`[mock-sms] ${phone}: ${text}`);
  }
  async verify(_phone: string, _otp: string) { return true; }
}

/**
 * Native MSG91 OTP API integration. The MSG91 OTP template must have an
 * approved DLT mapping and sender ID in the MSG91 console. MSG91's template
 * owns the sender/DLT mapping; the API takes its MSG91 template_id.
 */
export class Msg91Otp implements SmsAdapter {
  private readonly baseUrl = 'https://control.msg91.com/api/v5';
  constructor(
    private readonly authKey: string,
    private readonly templateId: string,
    private readonly log: (msg: string) => void = () => {},
  ) {}

  private mobile(phone: string) {
    const value = phone.replace(/\D/g, '');
    if (!/^\d{10,15}$/.test(value)) throw new AppError('BAD_REQUEST', 'Phone number must include its country code.');
    return value;
  }

  private async request(url: URL, init: RequestInit) {
    const response = await fetch(url, {
      ...init,
      headers: { accept: 'application/json', authkey: this.authKey, ...(init.headers ?? {}) },
      signal: AbortSignal.timeout(8000),
    });
    let payload: Record<string, unknown> = {};
    try { payload = await response.json() as Record<string, unknown>; } catch { /* response is validated below */ }
    if (!response.ok) {
      this.log(`[msg91] request failed with HTTP ${response.status}`);
      throw new AppError('INTERNAL', 'OTP provider request failed.', 502);
    }
    return payload;
  }

  async send(phone: string, otp: string) {
    if (!/^\d{6}$/.test(otp)) throw new AppError('BAD_REQUEST', 'OTP must contain six digits.');
    const url = new URL(`${this.baseUrl}/otp`);
    url.search = new URLSearchParams({
      template_id: this.templateId,
      mobile: this.mobile(phone),
      otp,
      otp_length: '6',
      otp_expiry: '5',
      realTimeResponse: '1',
    }).toString();
    const payload = await this.request(url, { method: 'POST', headers: { 'content-type': 'application/json' }, body: '{}' });
    if (payload.type !== 'success') {
      this.log('[msg91] OTP send rejected by provider');
      throw new AppError('INTERNAL', 'Could not send the OTP.', 502);
    }
    const requestId = typeof payload.request_id === 'string' ? payload.request_id : 'accepted';
    this.log(`[msg91] OTP accepted by provider; request_id=${requestId}`);
  }

  async verify(phone: string, otp: string) {
    if (!/^\d{6}$/.test(otp)) return false;
    const url = new URL(`${this.baseUrl}/otp/verify`);
    url.search = new URLSearchParams({ mobile: this.mobile(phone), otp }).toString();
    const payload = await this.request(url, { method: 'GET' });
    const verified = payload.type === 'success';
    this.log(`[msg91] OTP verification ${verified ? 'accepted' : 'rejected'} by provider`);
    return verified;
  }
}

/** Legacy generic HTTP transport retained only for controlled migration to MSG91. */
export class HttpSms implements SmsAdapter {
  constructor(private url: string, private token: string) {}
  async send(phone: string, otp: string) {
    const res = await fetch(this.url, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${this.token}` },
      body: JSON.stringify({ to: phone, message: `Your Demandly code is ${otp}. It expires in 5 minutes.` }),
      signal: AbortSignal.timeout(8000),
    });
    if (!res.ok) throw new AppError('INTERNAL', 'Could not send the SMS.', 502);
  }
  async verify(_phone: string, _otp: string) { return true; }
}

export function createSms(cfg: Config, log: (m: string) => void): SmsAdapter {
  if (cfg.smsProvider === 'msg91') return new Msg91Otp(cfg.msg91AuthKey, cfg.msg91OtpTemplateId, log);
  if (cfg.smsProvider === 'http') return new HttpSms(cfg.smsHttpUrl, cfg.smsHttpToken);
  return new MockSms(log);
}
