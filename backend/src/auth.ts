import type { FastifyReply, FastifyRequest } from 'fastify';
import { AppError } from './errors.js';
import { verifyJwt } from './crypto.js';
import type { Config } from './config.js';

export type Role = 'admin' | 'brand' | 'retailer' | 'partner' | 'rider' | 'customer';
export interface Principal { userId: string; role: Role; brandId?: string; retailerId?: string }

declare module 'fastify' {
  interface FastifyRequest { principal: Principal | null }
}

export function makeAuth(cfg: Config) {
  const authenticate = async (req: FastifyRequest, _reply: FastifyReply) => {
    const h = req.headers.authorization;
    if (!h || !h.startsWith('Bearer ')) throw new AppError('UNAUTHORIZED', 'Missing bearer token.');
    const c = verifyJwt(h.slice(7), cfg.jwtSecret, 'access');
    req.principal = {
      userId: c.sub,
      role: c.role as Role,
      brandId: typeof c.brand_id === 'string' ? c.brand_id : undefined,
      retailerId: typeof c.retailer_id === 'string' ? c.retailer_id : undefined,
    };
  };
  /** Authenticate, then require one of the roles. brand_id / retailer_id always come from the token. */
  const requireRole = (...roles: Role[]) => async (req: FastifyRequest, reply: FastifyReply) => {
    await authenticate(req, reply);
    const p = req.principal!;
    if (!roles.includes(p.role)) throw new AppError('NOT_ALLOWED', 'Your role cannot use this endpoint.');
    if (p.role === 'brand' && !p.brandId) throw new AppError('NOT_ALLOWED', 'No brand profile for this user.');
    if (p.role === 'retailer' && !p.retailerId) throw new AppError('NOT_ALLOWED', 'No retailer profile for this user.');
  };
  return { authenticate, requireRole };
}

export const me = (req: FastifyRequest): Principal => req.principal as Principal;
