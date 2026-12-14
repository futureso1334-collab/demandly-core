export class AppError extends Error {
  constructor(public code: string, message: string, public status: number = STATUS[code] ?? 400) {
    super(message);
  }
}

// HTTP status per error code. Codes from the contract keep their names; the few
// extra codes (UNAUTHORIZED, INVALID_OTP, NOT_FOUND, INVALID_SIGNATURE, INTERNAL) are additions.
export const STATUS: Record<string, number> = {
  UNKNOWN_QR: 404, SALE_ID_REUSED: 409, ALREADY_SOLD: 409, NOT_IN_YOUR_STOCK: 409,
  RETAILER_NOT_APPROVED: 403, EXPIRED: 422, BAD_PRICE: 422,
  BAD_REQUEST: 400, REQUEST_ID_REUSED: 409, OTP_RATE_LIMIT: 429, NOT_ALLOWED: 403,
  NOT_AVAILABLE: 409, NOT_IN_TRANSIT_TO_YOU: 409, UNIT_RESERVED: 409, STOCK_LIMIT: 422,
  CAPACITY_EXCEEDED: 422, RESTOCK_NOT_ALLOWED: 422, DONATE_NOT_ALLOWED: 422, OUT_OF_STOCK: 409,
  ORDER_CHANGED: 409, BAD_PROOF: 422, BUNDLE_MISMATCH: 422, UNKNOWN_SALE: 404,
  ALREADY_REVERSED: 409, BAD_AMOUNT: 422, UNKNOWN_SETTLEMENT: 404, AMOUNT_MISMATCH: 409,
  DUPLICATE_PAYMENT: 409, CAP_EXCEEDED: 422, FEATURE_DISABLED: 403,
  UNAUTHORIZED: 401, INVALID_OTP: 401, NOT_FOUND: 404, INVALID_SIGNATURE: 400, INTERNAL: 500,
  NOT_CONFIGURED: 503, UPSTREAM_FAILED: 502, EMAIL_FAILED: 502,
};

export const DB_CODES = new Set(Object.keys(STATUS).filter((c) => !['UNAUTHORIZED', 'INVALID_OTP', 'NOT_FOUND', 'INVALID_SIGNATURE', 'INTERNAL', 'NOT_CONFIGURED', 'UPSTREAM_FAILED', 'EMAIL_FAILED'].includes(c)));

const MESSAGES: Record<string, string> = {
  UNKNOWN_QR: 'This QR code is not recognised.',
  SALE_ID_REUSED: 'This sale id was already used for a different unit.',
  ALREADY_SOLD: 'This unit has already been sold.',
  NOT_IN_YOUR_STOCK: 'This unit is not in your stock.',
  RETAILER_NOT_APPROVED: 'Your shop is not approved yet.',
  EXPIRED: 'This unit is expired.',
  BAD_PRICE: 'The price is not valid for this product.',
  REQUEST_ID_REUSED: 'This request id was already used with different data.',
  OTP_RATE_LIMIT: 'Too many codes requested. Try again later.',
  NOT_ALLOWED: 'You are not allowed to do this.',
  NOT_AVAILABLE: 'One or more units are not available.',
  NOT_IN_TRANSIT_TO_YOU: 'One or more units are not in transit to you.',
  BAD_AMOUNT: 'The amount is not valid.',
  UNKNOWN_SETTLEMENT: 'Unknown settlement.',
  AMOUNT_MISMATCH: 'The paid amount does not match the settlement.',
  DUPLICATE_PAYMENT: 'A second payment was made for this settlement.',
  FEATURE_DISABLED: 'This feature is not enabled.',
  STOCK_LIMIT: 'The stock limit for this shop would be exceeded.',
  BAD_REQUEST: 'The request is not valid.',
};

export function messageFor(code: string): string {
  return MESSAGES[code] ?? code.toLowerCase().replace(/_/g, ' ');
}

interface PgErrorLike { code?: string; message?: string; constraint?: string; detail?: string }

/** Turn a database error into an AppError. RAISE EXCEPTION 'CODE' arrives as SQLSTATE P0001 with the code as message. */
export function mapDbError(e: unknown): AppError | null {
  if (e instanceof AppError) return e;
  const err = e as PgErrorLike;
  if (!err || typeof err !== 'object') return null;
  if (err.code === 'P0001' && err.message && DB_CODES.has(err.message)) {
    return new AppError(err.message, messageFor(err.message));
  }
  switch (err.code) {
    case '23505': return new AppError('BAD_REQUEST', 'A record with these values already exists.', 409);
    case '23503': return new AppError('BAD_REQUEST', 'A referenced record does not exist.');
    case '23514': case '22P02': case '22007': case '22008': case '22003':
      return new AppError('BAD_REQUEST', 'A value is out of range or malformed.');
    default: return null;
  }
}

export const RETRYABLE_PG = new Set(['40001', '40P01']);
