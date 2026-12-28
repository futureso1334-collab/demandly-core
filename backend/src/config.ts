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
  smsProvider: 'mock' | 'http' | 'msg91';
  msg91AuthKey: string;
  msg91OtpTemplateId: string;
  smsHttpUrl: string;
  smsHttpToken: string;
  devFixedOtp: string | null;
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
  reportEmailProvider: 'none' | 'resend';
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

  const jwtSecret = need(env, 'JWT_SECRET');
  const otpSecret = need(env, 'OTP_SECRET');

  if (jwtSecret.length < 32 || otpSecret.length < 32) {
    throw new Error('JWT_SECRET and OTP_SECRET must be at least 32 characters');
  }
  if (jwtSecret === otpSecret) {
    throw new Error('JWT_SECRET and OTP_SECRET must differ');
  }

  // OTP SMS configuration remains unchanged.
  if (prod && !env.SMS_PROVIDER) {
    throw new Error('Production requires an explicit SMS_PROVIDER and real gateway credentials');
  }
  const smsProvider = (env.SMS_PROVIDER ?? 'mock') as Config['smsProvider'];
  if (!['mock', 'http', 'msg91'].includes(smsProvider)) {
    throw new Error('SMS_PROVIDER must be mock, http, or msg91');
  }
  if (smsProvider === 'msg91') {
    need(env, 'MSG91_AUTH_KEY');
    need(env, 'MSG91_OTP_TEMPLATE_ID');
  }
  if (smsProvider === 'http') {
    need(env, 'SMS_HTTP_URL');
    need(env, 'SMS_HTTP_TOKEN');
  }

  // Report delivery uses email only. Missing Resend credentials are allowed.
  const reportEmailProvider =
    env.REPORT_EMAIL_PROVIDER ?? (env.RESEND_API_KEY ? 'resend' : 'none');

  if (!['none', 'resend'].includes(reportEmailProvider)) {
    throw new Error('REPORT_EMAIL_PROVIDER must be none or resend');
  }

  if (prod && !env.RAZORPAY_MODE) {
    throw new Error('Production requires explicit RAZORPAY_MODE=live and real Razorpay credentials');
  }
  const razorpayMode = (env.RAZORPAY_MODE ?? 'mock') as Config['razorpayMode'];
  if (!['mock', 'live'].includes(razorpayMode)) {
    throw new Error('RAZORPAY_MODE must be mock or live');
  }

  const devFixedOtp = env.DEV_FIXED_OTP ? env.DEV_FIXED_OTP : null;
  if (devFixedOtp && prod) {
    throw new Error('DEV_FIXED_OTP is not allowed in production');
  }
  if (devFixedOtp && !/^[0-9]{6}$/.test(devFixedOtp)) {
    throw new Error('DEV_FIXED_OTP must be 6 digits');
  }
  if (prod && smsProvider === 'mock') {
    throw new Error('SMS_PROVIDER=mock is not allowed in production');
  }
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
  if (
    prod &&
    Buffer.from(webhookEncryptionKey, 'base64').length !== 32
  ) {
    throw new Error(
      'WEBHOOK_ENCRYPTION_KEY must be base64-encoded 32 bytes in production',
    );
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
    smsProvider,
    smsHttpUrl: env.SMS_HTTP_URL ?? '',
    smsHttpToken: env.SMS_HTTP_TOKEN ?? '',
    msg91AuthKey: env.MSG91_AUTH_KEY ?? '',
    msg91OtpTemplateId: env.MSG91_OTP_TEMPLATE_ID ?? '',
    devFixedOtp,
    razorpayMode,
    allowMockPayments,
    razorpayKeyId:
      razorpayMode === 'live'
        ? need(env, 'RAZORPAY_KEY_ID')
        : (env.RAZORPAY_KEY_ID ?? ''),
    razorpayKeySecret:
      razorpayMode === 'live'
        ? need(env, 'RAZORPAY_KEY_SECRET')
        : (env.RAZORPAY_KEY_SECRET ?? ''),
    razorpayWebhookSecret:
      razorpayMode === 'live' || allowMockPayments
        ? need(env, 'RAZORPAY_WEBHOOK_SECRET')
        : (env.RAZORPAY_WEBHOOK_SECRET ?? ''),
    webhookEncryptionKey,
    soldAtMaxFutureSec: int(env, 'SOLD_AT_MAX_FUTURE_SECONDS', 300),
    soldAtMaxAgeDays: int(env, 'SOLD_AT_MAX_AGE_DAYS', 30),
    authRateLimitPerMinute: int(env, 'AUTH_RATE_LIMIT_PER_MINUTE', 20),
    defaultCurrency: 'INR',
    openAiApiKey: need(env, 'OPENAI_API_KEY'),
    openAiModel: env.OPENAI_MODEL ?? 'gpt-4o-mini',
    openAiTimeoutMs: int(env, 'OPENAI_TIMEOUT_MS', 30000),
    reportEmailProvider: reportEmailProvider as Config['reportEmailProvider'],
    resendApiKey: env.RESEND_API_KEY ?? '',
    reportFromEmail: env.REPORT_FROM_EMAIL ?? '',
    reportReplyTo: env.REPORT_REPLY_TO ?? '',
  };
}
