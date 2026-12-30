import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
type MailResult = { messageId?: string };
type Transport = {
  sendMail(message: {
    from: string;
    to: string | string[];
    bcc?: string[];
    subject: string;
    text: string;
    html?: string;
  }): Promise<MailResult>;
};
type NodemailerModule = {
  createTransport(options: {
    host: string;
    port: number;
    secure: boolean;
    auth: { user: string; pass: string };
    connectionTimeout: number;
    greetingTimeout: number;
    socketTimeout: number;
  }): Transport;
};
export type SmtpConfig = {
  smtpHost: string; smtpPort: number; smtpUser: string; smtpPass: string; emailFrom: string;
};
export function createSmtpTransport(cfg: SmtpConfig): Transport {
  if (!cfg.smtpHost || !cfg.smtpUser || !cfg.smtpPass || !cfg.emailFrom) throw new Error('SMTP is not configured');
  const nodemailer = require('nodemailer') as NodemailerModule;
  return nodemailer.createTransport({
    host: cfg.smtpHost, port: cfg.smtpPort, secure: cfg.smtpPort === 465,
    auth: { user: cfg.smtpUser, pass: cfg.smtpPass },
    connectionTimeout: 15000, greetingTimeout: 15000, socketTimeout: 20000,
  });
}
