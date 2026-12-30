import type { Config } from '../config.js';
import { AppError } from '../errors.js';
import { createSmtpTransport } from '../adapters/smtp.js';

export interface OtpDeliveryProvider { readonly channel: string; sendOtp(email: string, code: string): Promise<void>; }
export interface VerifiedOAuthIdentity { subject: string; email: string; name: string; }
export interface OAuthIdentityProvider { readonly name: string; exchangeCode(code: string, redirectUri: string): Promise<VerifiedOAuthIdentity>; }

export class SmtpEmailOtpProvider implements OtpDeliveryProvider {
  readonly channel = 'email';
  private readonly transport;
  constructor(private readonly cfg: Config) { this.transport = createSmtpTransport(cfg); }
  async sendOtp(email: string, code: string): Promise<void> {
    try {
      await this.transport.sendMail({
        from: this.cfg.emailFrom, to: email, subject: 'Your Demora sign-in code',
        text: `Your Demora verification code is ${code}. It expires in 5 minutes. If you did not request it, ignore this email.`,
      });
    } catch (error) {
      const message = error instanceof Error ? error.message : 'SMTP delivery failed';
      throw new AppError('UPSTREAM_ERROR', `SMTP email delivery failed: ${message.slice(0, 240)}`, 502);
    }
  }
}
export class ResendEmailOtpProvider implements OtpDeliveryProvider {
  readonly channel = 'email';
  constructor(private readonly apiKey: string, private readonly from: string) {}
  async sendOtp(email: string, code: string): Promise<void> {
    let response: Response;
    try {
      response = await fetch('https://api.resend.com/emails', {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(12000),
        headers: { authorization: `Bearer ${this.apiKey}`, 'content-type': 'application/json' },
        body: JSON.stringify({ from: this.from, to: [email], subject: 'Your Demora sign-in code',
          text: `Your Demora verification code is ${code}. It expires in 5 minutes. If you did not request it, ignore this email.` }),
      });
    } catch (error) {
      const message = error instanceof Error ? error.message : 'network request failed';
      throw new Error(`Resend HTTP request failed: ${message.slice(0, 180)}`);
    }
    if (!response.ok) {
      let providerMessage = 'No provider message';
      try {
        const payload = await response.json() as { message?: unknown; name?: unknown; error?: unknown };
        const raw = [payload.message, payload.name, payload.error]
          .filter((value) => typeof value === 'string')
          .join(': ');
        if (raw) {
          providerMessage = raw
            .replace(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}/gi, '[email]')
            .replace(/Bearer\\s+\\S+/gi, 'Bearer [redacted]')
            .replace(/re_[A-Za-z0-9_]+/g, '[redacted]')
            .slice(0, 180);
        }
      } catch {
        providerMessage = 'Provider returned a non-JSON error response';
      }
      throw new Error(`Resend rejected email delivery (HTTP ${response.status}): ${providerMessage}`);
    }
  }
}
export function createEmailOtpProvider(cfg: Config): OtpDeliveryProvider | null {
  if (cfg.emailProvider === 'smtp') return new SmtpEmailOtpProvider(cfg);
  if (cfg.emailProvider === 'resend' && cfg.resendApiKey && cfg.emailFrom) return new ResendEmailOtpProvider(cfg.resendApiKey, cfg.emailFrom);
  return null;
}
export class GoogleOAuthProvider implements OAuthIdentityProvider {
  readonly name = 'google';
  constructor(private readonly clientId: string, private readonly clientSecret: string) {}
  async exchangeCode(code: string, redirectUri: string): Promise<VerifiedOAuthIdentity> {
    const tokenRes = await fetch('https://oauth2.googleapis.com/token', {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(10000),
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ code, client_id: this.clientId, client_secret: this.clientSecret, redirect_uri: redirectUri, grant_type: 'authorization_code' }),
    });
    if (!tokenRes.ok) throw new AppError('UNAUTHORIZED', 'Google authorization code was rejected.');
    const token = await tokenRes.json() as { access_token?: string };
    if (!token.access_token) throw new AppError('UNAUTHORIZED', 'Google did not return an access token.');
    const profileRes = await fetch('https://openidconnect.googleapis.com/v1/userinfo', {
      headers: { authorization: `Bearer ${token.access_token}` }, signal: AbortSignal.timeout(10000),
    });
    if (!profileRes.ok) throw new AppError('UNAUTHORIZED', 'Could not verify the Google account.');
    const profile = await profileRes.json() as { sub?: string; email?: string; email_verified?: boolean; name?: string };
    if (!profile.sub || !profile.email || profile.email_verified !== true) throw new AppError('UNAUTHORIZED', 'Google account email is not verified.');
    return { subject: profile.sub, email: profile.email.trim().toLowerCase(), name: profile.name ?? '' };
  }
}
export function createGoogleOAuthProvider(cfg: Config): OAuthIdentityProvider | null {
  return cfg.googleClientId && cfg.googleClientSecret ? new GoogleOAuthProvider(cfg.googleClientId, cfg.googleClientSecret) : null;
}
