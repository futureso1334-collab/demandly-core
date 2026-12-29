import type { FastifyReply, FastifyRequest } from 'fastify';
import { AppError } from './errors.js';
import { verifyJwt } from './crypto.js';
import type { Config } from './config.js';
import type { Db } from './db.js';

export type Role = 'admin' | 'brand' | 'retailer' | 'partner' | 'rider' | 'customer';
export interface Principal { userId: string; role: Role; brandId?: string; retailerId?: string }

declare module 'fastify' {
  interface FastifyRequest { principal: Principal | null }
}

export function makeAuth(cfg: Config, db?: Db) {
  const authenticate = async (req: FastifyRequest, _reply: FastifyReply) => {
    const h = req.headers.authorization;
    const cookies = Object.fromEntries((req.headers.cookie ?? '').split(';').map(part => part.trim()).filter(Boolean).map(part => { const i=part.indexOf('='); return i < 0 ? [part,''] : [part.slice(0,i), decodeURIComponent(part.slice(i+1))]; }));
    const token = h?.startsWith('Bearer ') ? h.slice(7) : cookies.demandly_access;
    if (!token) throw new AppError('UNAUTHORIZED', 'Missing access session.');
    const c = verifyJwt(token, cfg.jwtSecret, 'access');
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
    if (db) {
      const user = await db.query<{ status: string }>(
        'SELECT status FROM users WHERE id=$1 AND role=$2',
        [p.userId,p.role],
      );
      if (!user.rows[0] || user.rows[0].status !== 'active') {
        throw new AppError('NOT_ALLOWED', 'This account is not active.');
      }
      if (p.role === 'brand') {
        const profile = await db.query<{ id: string; status: string }>(
          'SELECT id,status FROM brands WHERE user_id=$1',[p.userId],
        );
        if (!profile.rows[0] || profile.rows[0].id !== p.brandId || profile.rows[0].status !== 'approved') {
          throw new AppError('NOT_ALLOWED', 'Brand account is awaiting approval.');
        }
      } else if (p.role === 'retailer') {
        const profile = await db.query<{ id: string; status: string }>(
          'SELECT id,status FROM retailers WHERE user_id=$1',[p.userId],
        );
        if (!profile.rows[0] || profile.rows[0].id !== p.retailerId || profile.rows[0].status !== 'approved') {
          throw new AppError('NOT_ALLOWED', 'Retailer account is awaiting approval.');
        }
      } else if (p.role === 'partner') {
        const profile = await db.query<{ status: string }>(
          'SELECT status FROM partners WHERE user_id=$1',[p.userId],
        );
        if (profile.rows[0]?.status !== 'approved') {
          throw new AppError('NOT_ALLOWED', 'Partner account is awaiting approval.');
        }
      } else if (p.role === 'rider') {
        const profile = await db.query<{ active: boolean }>(
          'SELECT active FROM riders WHERE user_id=$1',[p.userId],
        );
        if (!profile.rows[0]?.active) {
          throw new AppError('NOT_ALLOWED', 'Rider account is awaiting operations approval.');
        }
      }
    }
  };
  return { authenticate, requireRole };
}

export const me = (req: FastifyRequest): Principal => req.principal as Principal;
