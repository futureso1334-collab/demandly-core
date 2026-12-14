import { createHash, createHmac, randomBytes, randomInt, timingSafeEqual } from 'node:crypto';
import { AppError } from './errors.js';

const b64u = (b: Buffer | string) => Buffer.from(b).toString('base64url');

export interface JwtClaims { sub: string; typ: string; iat: number; exp: number; [k: string]: unknown }

export function signJwt(payload: Record<string, unknown>, secret: string, ttlSec: number, nowMs = Date.now()): string {
  const iat = Math.floor(nowMs / 1000);
  const head = b64u(JSON.stringify({ alg: 'HS256', typ: 'JWT' }));
  const body = b64u(JSON.stringify({ ...payload, iat, exp: iat + ttlSec }));
  const sig = createHmac('sha256', secret).update(`${head}.${body}`).digest('base64url');
  return `${head}.${body}.${sig}`;
}

export function verifyJwt(token: string, secret: string, expectedTyp: string, nowMs = Date.now()): JwtClaims {
  const bad = () => new AppError('UNAUTHORIZED', 'Invalid or expired token.');
  const parts = token.split('.');
  if (parts.length !== 3) throw bad();
  const [head, body, sig] = parts;
  let header: { alg?: string };
  try { header = JSON.parse(Buffer.from(head, 'base64url').toString('utf8')); } catch { throw bad(); }
  if (header.alg !== 'HS256') throw bad();                       // blocks alg=none and algorithm confusion
  const want = createHmac('sha256', secret).update(`${head}.${body}`).digest();
  const got = Buffer.from(sig, 'base64url');
  if (got.length !== want.length || !timingSafeEqual(got, want)) throw bad();
  let claims: JwtClaims;
  try { claims = JSON.parse(Buffer.from(body, 'base64url').toString('utf8')); } catch { throw bad(); }
  if (typeof claims.exp !== 'number' || claims.exp * 1000 <= nowMs) throw bad();
  if (claims.typ !== expectedTyp || typeof claims.sub !== 'string') throw bad();
  return claims;
}

export const newOtpCode = (): string => String(randomInt(0, 1_000_000)).padStart(6, '0');

/** The database stores only this HMAC, never the code. */
export function otpHash(secret: string, phone: string, code: string): Buffer {
  return createHmac('sha256', secret).update(`otp:${phone}:${code}`).digest();
}

export const newRefreshToken = (): string => randomBytes(32).toString('base64url');
export const hashToken = (t: string): Buffer => createHash('sha256').update(t).digest();

export function hmacHex(secret: string, data: string | Buffer): string {
  return createHmac('sha256', secret).update(data).digest('hex');
}

export function safeEqualHex(a: string, b: string): boolean {
  const x = Buffer.from(a, 'utf8'), y = Buffer.from(b, 'utf8');
  return x.length === y.length && timingSafeEqual(x, y);
}

/** Razorpay webhook: HMAC-SHA256 of the raw request body with the webhook secret, hex. */
export function verifyRazorpayWebhook(rawBody: Buffer, signature: string | undefined, secret: string): boolean {
  if (!signature) return false;
  return safeEqualHex(hmacHex(secret, rawBody), signature);
}
