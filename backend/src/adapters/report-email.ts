/** Report delivery channel boundary (email via Resend). */

export interface ReportEmailMessage {
  to: string;
  bcc?: string[];
  subject: string;
  text: string;
  html?: string;
}

export interface ReportEmailProvider {
  readonly name: 'resend';
  send(
    msg: ReportEmailMessage,
    idempotencyKey: string,
  ): Promise<{ providerId: string }>;
}

export interface ReportEmailConfig {
  provider: 'none' | 'resend';
  resendApiKey: string;
  resendFrom: string;
  resendReplyTo?: string;
}

export function createReportEmailProvider(
  cfg: ReportEmailConfig,
): ReportEmailProvider | null {
  if (
    cfg.provider === 'resend' &&
    cfg.resendApiKey.trim() &&
    cfg.resendFrom.trim()
  ) {
    return new ResendReportEmail(cfg);
  }
  return null;
}

class ResendReportEmail implements ReportEmailProvider {
  readonly name = 'resend' as const;

  constructor(private readonly cfg: ReportEmailConfig) {}

  async send(
    msg: ReportEmailMessage,
    idempotencyKey: string,
  ): Promise<{ providerId: string }> {
    const to = normalizeReportEmails([msg.to]);

    if (to.length !== 1) {
      throw new Error('Invalid report email recipient');
    }
    if (!msg.subject.trim() || !msg.text.trim()) {
      throw new Error('Report email subject or content is empty');
    }
    if (!idempotencyKey.trim() || idempotencyKey.length > 256) {
      throw new Error('Invalid report email idempotency key');
    }

    const bcc = normalizeReportEmails(msg.bcc ?? [])
      .filter(email => email !== to[0]);

    const response = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      redirect: 'error',
      signal: AbortSignal.timeout(15_000),
      headers: {
        authorization: `Bearer ${this.cfg.resendApiKey}`,
        'content-type': 'application/json',
        'idempotency-key': idempotencyKey,
      },
      body: JSON.stringify({
        from: this.cfg.resendFrom,
        to,
        ...(bcc.length ? { bcc } : {}),
        ...(this.cfg.resendReplyTo
          ? { reply_to: this.cfg.resendReplyTo }
          : {}),
        subject: msg.subject,
        text: msg.text,
        ...(msg.html ? { html: msg.html } : {}),
      }),
    });

    const body = await response.json().catch(() => ({})) as {
      id?: string;
    };

    if (!response.ok) {
      throw new Error(
        `Resend rejected report email (HTTP ${response.status})`,
      );
    }

    if (!body.id) {
      throw new Error('Resend response did not contain an email ID');
    }

    return { providerId: body.id };
  }
}

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export function normalizeReportEmails(
  list: (string | null | undefined)[],
): string[] {
  const seen = new Set<string>();
  const out: string[] = [];

  for (const raw of list) {
    if (!raw) continue;

    const email = raw.trim().toLowerCase();

    if (!EMAIL_RE.test(email) || seen.has(email)) continue;

    seen.add(email);
    out.push(email);
  }

  return out;
}
