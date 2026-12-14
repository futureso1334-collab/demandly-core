import { AppError } from './errors.js';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (s: unknown): s is string => typeof s === 'string' && UUID.test(s);

export function encodeCursor(v: unknown): string {
  return Buffer.from(JSON.stringify(v)).toString('base64url');
}
export function decodeCursor<T>(c: string | undefined): T | null {
  if (!c) return null;
  try { return JSON.parse(Buffer.from(c, 'base64url').toString('utf8')) as T; }
  catch { throw new AppError('BAD_REQUEST', 'Invalid cursor.'); }
}

/** One UUID per user action, sent by the client and reused on every retry. */
export function requestId(headers: Record<string, unknown>): string {
  const v = headers['idempotency-key'];
  if (!isUuid(v)) throw new AppError('BAD_REQUEST', 'Idempotency-Key header (a UUID) is required.');
  return v.toLowerCase();
}

/** Sorted and de-duplicated, so a retry with the same set always sends identical arguments. */
export const canonicalQrs = (qrs: string[]): string[] => [...new Set(qrs)].sort();

/** sold_at comes from the device clock: reject values that cannot be real. */
export function checkSoldAt(soldAt: string, nowMs: number, maxFutureSec: number, maxAgeDays: number): string {
  const t = Date.parse(soldAt);
  if (Number.isNaN(t)) throw new AppError('BAD_REQUEST', 'sold_at is not a valid time.');
  if (t > nowMs + maxFutureSec * 1000) throw new AppError('BAD_REQUEST', 'sold_at is in the future.');
  if (t < nowMs - maxAgeDays * 86400_000) throw new AppError('BAD_REQUEST', 'sold_at is too old.');
  return new Date(t).toISOString();
}

export const limitParam = { type: 'integer', minimum: 1, maximum: 100, default: 25 } as const;
export const listQuery = {
  type: 'object', additionalProperties: false,
  properties: { cursor: { type: 'string', maxLength: 512 }, limit: limitParam },
} as const;

export const istDayStartSql = `(date_trunc('day', now() AT TIME ZONE 'Asia/Kolkata') AT TIME ZONE 'Asia/Kolkata')`;
