import { createHash } from 'node:crypto';
import Fastify, { type FastifyInstance } from 'fastify';
import type { Config } from './config.js';
import { createDb, type Db } from './db.js';
import { AppError, mapDbError } from './errors.js';
import { makeAuth } from './auth.js';
import { createSms, type SmsAdapter } from './adapters/sms.js';
import { createGateway, type PaymentGateway } from './adapters/razorpay.js';
import { FraudMonitor } from './fraud.js';
import type { Ctx } from './context.js';
import { authRoutes } from './routes/auth.js';
import { meRoutes } from './routes/me.js';
import { adminRoutes } from './routes/admin.js';
import { catalogRoutes } from './routes/catalog.js';
import { stockRoutes } from './routes/stock.js';
import { salesRoutes } from './routes/sales.js';
import { moneyRoutes, payPageRoute } from './routes/money.js';
import { webhookRoutes } from './routes/webhooks.js';
import { disputeRoutes } from './routes/disputes.js';
import { brandRoutes } from './routes/brand.js';
import { moduleRoutes } from './routes/modules.js';
import { agentRoutes } from './routes/agents.js';
import { orderRoutes } from './routes/orders.js';

declare module 'fastify' { interface FastifyRequest { rawBody?: Buffer } }

export interface Deps { cfg: Config; db?: Db; sms?: SmsAdapter; gateway?: PaymentGateway }

export async function buildApp(deps: Deps): Promise<{ app: FastifyInstance; ctx: Ctx }> {
  const { cfg } = deps;
  const app = Fastify({
    logger: cfg.nodeEnv === 'test' ? false : { level: 'info', redact: ['req.headers.authorization', 'req.headers["x-razorpay-signature"]'] },
    trustProxy: cfg.trustProxy,
    bodyLimit: 8_000_000,
    ajv: { customOptions: { removeAdditional: false, coerceTypes: false, useDefaults: true, allErrors: false } },
  });
  const db = deps.db ?? createDb(cfg.databaseUrl, cfg.dbPoolMax);
  const log = {
    info: (m: string) => app.log.info(m), warn: (m: string) => app.log.warn(m), error: (m: unknown) => app.log.error(m as object),
  };
  const ctx: Ctx = {
    cfg, db, log,
    sms: deps.sms ?? createSms(cfg, (m) => app.log.info(m)),
    gateway: deps.gateway ?? createGateway(cfg),
    fraud: new FraudMonitor(db),
    auth: makeAuth(cfg, db),
  };
  app.decorateRequest('principal', null);
  app.addHook('onClose', async () => { if (!deps.db) await db.close(); });

  // JSON parser that keeps the raw bytes (needed to verify webhook signatures).
  app.addContentTypeParser('application/json', { parseAs: 'buffer' }, (req, body: Buffer, done) => {
    req.rawBody = body;
    if (body.length === 0) return done(null, undefined);
    try { done(null, JSON.parse(body.toString('utf8'))); }
    catch { done(new AppError('BAD_REQUEST', 'Body is not valid JSON.'), undefined); }
  });

  // Security headers and CORS (allow-list only).
  app.addHook('onRequest', async (req, reply) => {
    reply.header('x-content-type-options', 'nosniff');
    reply.header('strict-transport-security', 'max-age=63072000; includeSubDomains; preload');
    reply.header('x-frame-options', 'DENY');
    reply.header('referrer-policy', 'no-referrer');
    reply.header('permissions-policy', 'camera=(), microphone=(), geolocation=()');
    reply.header('content-security-policy', "default-src 'none'; base-uri 'none'; object-src 'none'; frame-ancestors 'none'; form-action 'none'");
    reply.header('cache-control', 'no-store');
    const origin = req.headers.origin;
    if (origin && cfg.corsOrigins.includes(origin)) {
      reply.header('access-control-allow-origin', origin);
      reply.header('vary', 'Origin');
      reply.header('access-control-allow-headers', 'authorization, content-type, idempotency-key, x-api-key, x-lender-signature, x-razorpay-signature');
      reply.header('access-control-allow-methods', 'GET,POST,PATCH,PUT,DELETE,OPTIONS');
    }
    if (req.method === 'OPTIONS') return reply.code(204).send();
  });

  // Shared database-backed rate limits: every Render instance consumes the same
  // atomic counter. OTP also retains its per-phone challenge/attempt limits.
  app.addHook('onRequest', async (req) => {
    const route = req.url.split('?')[0];
    const authRoute = route.startsWith('/api/v1/auth/');
    const checkoutRoute = route === '/api/v1/customer/checkout';
    const webhookRoute = route === '/api/v1/webhooks/razorpay';
    if (!authRoute && !checkoutRoute && !webhookRoute) return;
    const limit = authRoute ? cfg.authRateLimitPerMinute : webhookRoute ? 120 : 10;
    if (limit === 0) return;
    const ipHash = createHash('sha256').update(req.ip).digest('hex');
    const bucket = `${route}:${ipHash}`;
    await db.query('DELETE FROM api_rate_limits WHERE expires_at < now()');
    const result = await db.query<{ hit_count: number }>(
      `INSERT INTO api_rate_limits(bucket_key, window_started_at, hit_count, expires_at)
       VALUES ($1, now(), 1, now() + interval '10 minutes')
       ON CONFLICT (bucket_key) DO UPDATE SET
         window_started_at = CASE
           WHEN api_rate_limits.window_started_at <= now() - interval '1 minute' THEN now()
           ELSE api_rate_limits.window_started_at END,
         hit_count = CASE
           WHEN api_rate_limits.window_started_at <= now() - interval '1 minute' THEN 1
           ELSE api_rate_limits.hit_count + 1 END,
         expires_at = now() + interval '10 minutes'
       RETURNING hit_count`,
      [bucket],
    );
    if (Number(result.rows[0]?.hit_count ?? 0) > limit) {
      throw new AppError(authRoute ? 'OTP_RATE_LIMIT' : 'RATE_LIMITED', 'Too many requests. Try again shortly.', 429);
    }
  });

  app.setErrorHandler((err, req, reply) => {
    const e = err as any;
    let out: AppError | null = null;
    if (e instanceof AppError) out = e;
    else if (e.validation) out = new AppError('BAD_REQUEST', `Invalid request: ${e.message}`);
    else if (typeof e.code === 'string' && e.code.startsWith('FST_ERR_CTP')) out = new AppError('BAD_REQUEST', 'Invalid request body.', e.statusCode ?? 400);
    else out = mapDbError(e);
    if (!out) {
      req.log.error(e);
      out = new AppError('INTERNAL', 'Something went wrong.', 500);
    }
    return reply.code(out.status).send({ error: { code: out.code, message: out.message } });
  });
  app.setNotFoundHandler((_req, reply) => reply.code(404).send({ error: { code: 'NOT_FOUND', message: 'Route not found.' } }));

  // Backwards-compatible root health check.
  app.get('/health', async (_req, reply) => { await db.query('SELECT 1'); return reply.type('text/plain; charset=utf-8').send('Okay true'); });
  await app.register(async (api) => {
    // Versioned health check for clients and deployment probes.
    api.get('/health', async () => { await db.query('SELECT 1'); return { ok: true }; });
    await authRoutes(api, ctx);
    await meRoutes(api, ctx);
    await adminRoutes(api, ctx);
    await catalogRoutes(api, ctx);
    await stockRoutes(api, ctx);
    await salesRoutes(api, ctx);
    await moneyRoutes(api, ctx);
    await webhookRoutes(api, ctx);
    await disputeRoutes(api, ctx);
    await brandRoutes(api, ctx);
    await moduleRoutes(api, ctx);
    await orderRoutes(api, ctx);
    await agentRoutes(api, ctx);
  }, { prefix: '/api/v1' });
  await payPageRoute(app, ctx);
  return { app, ctx };
}
