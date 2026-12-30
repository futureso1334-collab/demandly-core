import type { Config } from '../config.js';
import { AppError } from '../errors.js';

export interface OtpDeliveryProvider {
  readonly channel: string;
  sendOtp(email: string, code: string): Promise<void>;
}

export interface VerifiedOAuthIdentity {
  subject: string;
  email: string;
  name: string;
}

export interface OAuthIdentityProvider {
  readonly name: string;
  exchangeCode(code: string, redirectUri: string): Promise<VerifiedOAuthIdentity>;
}

/** Channel boundary: WhatsApp OTP can implement OtpDeliveryProvider without changing auth routes. */
export class ResendEmailOtpProvider implements OtpDeliveryProvider {
  readonly channel = 'email';
  constructor(private readonly apiKey: string, private readonly from: string) {}
  async sendOtp(email: string, code: string): Promise<void> {
    const response = await fetch('https://api.resend.com/emails', {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(15000),
      headers: { authorization: `Bearer ${this.apiKey}`, 'content-type': 'application/json' },
      body: JSON.stringify({
        from: this.from, to: [email], subject: 'Your Demora sign-in code',
        text: `Your Demora verification code is ${code}. It expires in 5 minutes. If you did not request it, ignore this email.`,
      }),
    });
    if (!response.ok) {
      let detail = '';
      try {
        const payload = await response.json() as { message?: string; name?: string };
        detail = [payload.name, payload.message].filter(Boolean).join(': ').slice(0, 300);
      } catch {
        detail = (await response.text().catch(() => '')).slice(0, 300);
      }
      throw new AppError('UPSTREAM_ERROR',
        `Resend rejected email delivery (HTTP ${response.status})${detail ? `: ${detail}` : ''}.`, 502);
    }
  }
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
    if (!profile.sub || !profile.email || profile.email_verified !== true) {
      throw new AppError('UNAUTHORIZED', 'Google account email is not verified.');
    }
    return { subject: profile.sub, email: profile.email.trim().toLowerCase(), name: profile.name ?? '' };
  }
}

export function createEmailOtpProvider(cfg: Config): OtpDeliveryProvider | null {
  return cfg.resendApiKey && cfg.reportFromEmail
    ? new ResendEmailOtpProvider(cfg.resendApiKey, cfg.reportFromEmail) : null;
}
export function createGoogleOAuthProvider(cfg: Config): OAuthIdentityProvider | null {
  return cfg.googleClientId && cfg.googleClientSecret
    ? new GoogleOAuthProvider(cfg.googleClientId, cfg.googleClientSecret) : null;
}
