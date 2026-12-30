export interface Config {
  nodeEnv: string;
  host: string;
  port: number;
  publicBaseUrl: string;
  corsOrigins: string[];
  trustProxy: boolean;
  databaseUrl: string;
  dbPoolMax: number;
  jwtSecret: string;
  otpSecret: string;
  accessTtlSec: number;
  refreshTtlSec: number;
  signupTtlSec: number;
  googleClientId: string;
  googleClientSecret: string;
  otpDevMode: boolean;
  razorpayMode: 'mock' | 'live';
  allowMockPayments: boolean;
  razorpayKeyId: string;
  razorpayKeySecret: string;
  razorpayWebhookSecret: string;
  webhookEncryptionKey: string;
  soldAtMaxFutureSec: number;
  soldAtMaxAgeDays: number;
  authRateLimitPerMinute: number;
  defaultCurrency: string;
  openAiApiKey: string;
  openAiModel: string;
  openAiTimeoutMs: number;
  emailProvider: 'none' | 'smtp' | 'resend';
  smtpHost: string;
  smtpPort: number;
  smtpUser: string;
  smtpPass: string;
  emailFrom: string;
  reportEmailProvider: 'none' | 'smtp' | 'resend';
  resendApiKey: string;
  reportFromEmail: string;
  reportReplyTo: string;
}

type Env = Record<string, string | undefined>;

function need(env: Env, key: string): string {
  const v = env[key];
  if (!v) throw new Error(`Missing required env var ${key}`);
  return v;
}

function int(env: Env, key: string, dflt: number): number {
  const v = env[key];
  if (v === undefined || v === '') return dflt;
  const n = Number(v);
  if (!Number.isInteger(n) || n < 0) {
    throw new Error(`${key} must be a non-negative integer`);
  }
  return n;
}

export function loadConfig(env: Env = process.env): Config {
  const nodeEnv = env.NODE_ENV ?? 'development';
  const prod = nodeEnv === 'production';

  const jwtSecret = env.JWT_SECRET ?? '';
  const otpSecret = env.OTP_SECRET ?? '';
  if (jwtSecret && jwtSecret.length < 32) throw new Error('JWT_SECRET must be at least 32 characters');
  if (otpSecret && otpSecret.length < 32) throw new Error('OTP_SECRET must be at least 32 characters');
  if (jwtSecret && otpSecret && jwtSecret === otpSecret) throw new Error('JWT_SECRET and OTP_SECRET must differ');

  const emailProvider = (env.EMAIL_PROVIDER ?? (env.SMTP_USER && env.SMTP_PASS ? 'smtp' : env.RESEND_API_KEY ? 'resend' : 'none')).toLowerCase();
  if (!['none', 'smtp', 'resend'].includes(emailProvider)) {
    throw new Error('EMAIL_PROVIDER must be none, smtp, or resend');
  }
  const smtpHost = env.SMTP_HOST ?? 'smtp.gmail.com';
  const smtpPort = int(env, 'SMTP_PORT', 587);
  const smtpUser = env.SMTP_USER ?? '';
  const smtpPass = env.SMTP_PASS ?? '';
  const emailFrom = env.EMAIL_FROM ?? env.REPORT_FROM_EMAIL ?? smtpUser;
  if (emailProvider === 'smtp' && (!smtpHost || !smtpUser || !smtpPass || !emailFrom)) {
    throw new Error('SMTP email provider requires SMTP_HOST, SMTP_USER, SMTP_PASS, and EMAIL_FROM');
  }

  const reportEmailProvider = (env.REPORT_EMAIL_PROVIDER ?? emailProvider).toLowerCase();
  if (!['none', 'smtp', 'resend'].includes(reportEmailProvider)) {
    throw new Error('REPORT_EMAIL_PROVIDER must be none, smtp, or resend');
  }

  if (prod && !env.RAZORPAY_MODE) {
    throw new Error('Production requires explicit RAZORPAY_MODE=live and real Razorpay credentials');
  }
  const razorpayMode = (env.RAZORPAY_MODE ?? 'mock') as Config['razorpayMode'];
  if (!['mock', 'live'].includes(razorpayMode)) {
    throw new Error('RAZORPAY_MODE must be mock or live');
  }

  const otpDevMode = env.OTP_DEV_MODE === 'true' && !prod;
  const allowMockPayments = env.ALLOW_MOCK_PAYMENTS === 'true';
  if (prod && razorpayMode === 'mock' && !allowMockPayments) {
    throw new Error('Production mock payments require ALLOW_MOCK_PAYMENTS=true');
  }
  if (allowMockPayments && razorpayMode !== 'mock') {
    throw new Error('ALLOW_MOCK_PAYMENTS=true is valid only with RAZORPAY_MODE=mock');
  }
  if (allowMockPayments) need(env, 'RAZORPAY_WEBHOOK_SECRET');

  const corsOrigins = (env.CORS_ORIGINS ?? '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
  if (corsOrigins.some((origin) => origin.includes('[') || origin.includes(']'))) {
    throw new Error('CORS_ORIGINS must be comma-separated URLs without square brackets');
  }
  if (prod && corsOrigins.length === 0) {
    throw new Error('Production requires at least one CORS_ORIGINS entry');
  }

  const webhookEncryptionKey = env.WEBHOOK_ENCRYPTION_KEY ?? '';
  if (prod && Buffer.from(webhookEncryptionKey, 'base64').length !== 32) {
    throw new Error('WEBHOOK_ENCRYPTION_KEY must be base64-encoded 32 bytes in production');
  }

  return {
    nodeEnv,
    host: env.HOST ?? '0.0.0.0',
    port: int(env, 'PORT', 3000),
    publicBaseUrl: (env.PUBLIC_BASE_URL ?? 'http://localhost:3000').replace(/\/$/, ''),
    corsOrigins,
    trustProxy: env.TRUST_PROXY === 'true',
    databaseUrl: need(env, 'DATABASE_URL'),
    dbPoolMax: int(env, 'DB_POOL_MAX', 10),
    jwtSecret,
    otpSecret,
    accessTtlSec: int(env, 'ACCESS_TTL_SECONDS', 900),
    refreshTtlSec: int(env, 'REFRESH_TTL_DAYS', 30) * 86400,
    signupTtlSec: 900,
    googleClientId: env.GOOGLE_CLIENT_ID ?? '',
    googleClientSecret: env.GOOGLE_CLIENT_SECRET ?? '',
    otpDevMode,
    razorpayMode,
    allowMockPayments,
    razorpayKeyId: razorpayMode === 'live' ? need(env, 'RAZORPAY_KEY_ID') : (env.RAZORPAY_KEY_ID ?? ''),
    razorpayKeySecret: razorpayMode === 'live' ? need(env, 'RAZORPAY_KEY_SECRET') : (env.RAZORPAY_KEY_SECRET ?? ''),
    razorpayWebhookSecret: razorpayMode === 'live' || allowMockPayments ? need(env, 'RAZORPAY_WEBHOOK_SECRET') : (env.RAZORPAY_WEBHOOK_SECRET ?? ''),
    webhookEncryptionKey,
    soldAtMaxFutureSec: int(env, 'SOLD_AT_MAX_FUTURE_SECONDS', 300),
    soldAtMaxAgeDays: int(env, 'SOLD_AT_MAX_AGE_DAYS', 30),
    authRateLimitPerMinute: int(env, 'AUTH_RATE_LIMIT_PER_MINUTE', 20),
    defaultCurrency: 'INR',
    openAiApiKey: env.OPENAI_API_KEY ?? '',
    openAiModel: env.OPENAI_MODEL ?? 'gpt-4o-mini',
    openAiTimeoutMs: int(env, 'OPENAI_TIMEOUT_MS', 30000),
    emailProvider: emailProvider as Config['emailProvider'],
    smtpHost,
    smtpPort,
    smtpUser,
    smtpPass,
    emailFrom,
    reportEmailProvider: reportEmailProvider as Config['reportEmailProvider'],
    resendApiKey: env.RESEND_API_KEY ?? '',
    reportFromEmail: emailFrom,
    reportReplyTo: env.REPORT_REPLY_TO ?? '',
  };
}
