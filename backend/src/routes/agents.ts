import type { FastifyInstance } from 'fastify';
import type { Ctx } from '../context.js';
import { me } from '../auth.js';
import { assertAgentRole } from '../agents/shared.js';
import { runSalesInsights } from '../agents/sales-insights.js';
import { runStockAdvisor } from '../agents/stock-advisor.js';
import { runRetailerSupport } from '../agents/retailer-support.js';
import { buildReport } from '../agents/report-agent.js';

const periodProps = {
  from: { type: 'string', format: 'date-time' },
  to: { type: 'string', format: 'date-time' },
  days: { type: 'integer', minimum: 1, maximum: 365 },
};

export async function agentRoutes(app: FastifyInstance, ctx: Ctx) {
  app.get('/agents', { preHandler: ctx.auth.authenticate }, async (req) => {
    const p = me(req);
    const common = ['sales-insights', 'stock-advisor', 'report-agent'];
    return { agents: p.role === 'retailer'
      ? [...common, 'retailer-support']
      : p.role === 'admin' || p.role === 'brand' ? common : [] };
  });

  app.post('/agents/sales-insights', {
    preHandler: ctx.auth.authenticate,
    schema: { body: { type: 'object', additionalProperties: false, properties: periodProps } },
  }, async (req) => {
    const p = me(req); assertAgentRole(p, ['admin', 'brand', 'retailer']);
    return runSalesInsights({ ctx, principal: p }, (req.body ?? {}) as any);
  });

  app.post('/agents/stock-advisor', {
    preHandler: ctx.auth.authenticate,
    schema: { body: { type: 'object', additionalProperties: false, properties: {
      retailer_id: { type: 'string', format: 'uuid' },
      target_days: { type: 'integer', minimum: 7, maximum: 60 },
    } } },
  }, async (req) => {
    const p = me(req); assertAgentRole(p, ['admin', 'brand', 'retailer']);
    return runStockAdvisor({ ctx, principal: p }, (req.body ?? {}) as any);
  });

  app.post('/agents/retailer-support', {
    preHandler: ctx.auth.requireRole('retailer'),
    schema: { body: { type: 'object', additionalProperties: false, properties: {
      order_id: { type: 'string', format: 'uuid' },
      limit: { type: 'integer', minimum: 1, maximum: 50 },
    } } },
  }, async (req) => runRetailerSupport({ ctx, principal: me(req) }, (req.body ?? {}) as any));

  app.post('/agents/report', {
    preHandler: ctx.auth.authenticate,
    schema: { body: { type: 'object', additionalProperties: false, properties: {
      period: { enum: ['daily', 'weekly'] },
      from: { type: 'string', format: 'date-time' },
      to: { type: 'string', format: 'date-time' },
    } } },
  }, async (req) => {
    const p = me(req); assertAgentRole(p, ['admin', 'brand', 'retailer']);
    return buildReport({ ctx, principal: p }, (req.body ?? {}) as any);
  });

}
