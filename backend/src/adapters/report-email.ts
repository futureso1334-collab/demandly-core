import { createSmtpTransport } from './smtp.js';
import type { SmtpConfig } from './smtp.js';
export interface ReportEmailMessage { to: string; bcc?: string[]; subject: string; text: string; html?: string; }
export interface ReportEmailProvider { readonly name: 'smtp' | 'resend'; send(msg: ReportEmailMessage, idempotencyKey: string): Promise<{ providerId: string }>; }
export interface ReportEmailConfig extends SmtpConfig { provider: 'none' | 'smtp' | 'resend'; resendApiKey: string; resendFrom: string; resendReplyTo?: string; }
export function createReportEmailProvider(cfg: ReportEmailConfig): ReportEmailProvider | null {
  if (cfg.provider === 'smtp') return new SmtpReportEmail(cfg);
  if (cfg.provider === 'resend' && cfg.resendApiKey.trim() && cfg.resendFrom.trim()) return new ResendReportEmail(cfg);
  return null;
}
class SmtpReportEmail implements ReportEmailProvider {
  readonly name = 'smtp' as const;
  private readonly transport;
  constructor(private readonly cfg: ReportEmailConfig) { this.transport = createSmtpTransport(cfg); }
  async send(msg: ReportEmailMessage, idempotencyKey: string): Promise<{ providerId: string }> {
    const to = normalizeReportEmails([msg.to]);
    if (to.length !== 1 || !msg.subject.trim() || !msg.text.trim() || !idempotencyKey.trim() || idempotencyKey.length > 256) throw new Error('Invalid report email');
    const bcc = normalizeReportEmails(msg.bcc ?? []).filter(email => email !== to[0]);
    const result = await this.transport.sendMail({ from: this.cfg.emailFrom, to: to[0], ...(bcc.length ? { bcc } : {}), subject: msg.subject, text: msg.text, ...(msg.html ? { html: msg.html } : {}) });
    return { providerId: result.messageId ?? `smtp-${Date.now()}` };
  }
}
class ResendReportEmail implements ReportEmailProvider {
  readonly name = 'resend' as const;
  constructor(private readonly cfg: ReportEmailConfig) {}
  async send(msg: ReportEmailMessage, idempotencyKey: string): Promise<{ providerId: string }> {
    const to = normalizeReportEmails([msg.to]);
    if (to.length !== 1 || !msg.subject.trim() || !msg.text.trim() || !idempotencyKey.trim() || idempotencyKey.length > 256) throw new Error('Invalid report email');
    const bcc = normalizeReportEmails(msg.bcc ?? []).filter(email => email !== to[0]);
    const response = await fetch('https://api.resend.com/emails', { method: 'POST', redirect: 'error', signal: AbortSignal.timeout(15000),
      headers: { authorization: `Bearer ${this.cfg.resendApiKey}`, 'content-type': 'application/json', 'idempotency-key': idempotencyKey },
      body: JSON.stringify({ from: this.cfg.resendFrom, to, ...(bcc.length ? { bcc } : {}), ...(this.cfg.resendReplyTo ? { reply_to: this.cfg.resendReplyTo } : {}), subject: msg.subject, text: msg.text, ...(msg.html ? { html: msg.html } : {}) }) });
    const body = await response.json().catch(() => ({})) as { id?: string };
    if (!response.ok) throw new Error(`Resend rejected report email (HTTP ${response.status})`);
    if (!body.id) throw new Error('Resend response did not contain an email ID');
    return { providerId: body.id };
  }
}
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
export function normalizeReportEmails(list: (string | null | undefined)[]): string[] {
  const seen = new Set<string>(); const out: string[] = [];
  for (const raw of list) { if (!raw) continue; const email = raw.trim().toLowerCase(); if (!EMAIL_RE.test(email) || seen.has(email)) continue; seen.add(email); out.push(email); }
  return out;
}
