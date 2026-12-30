import type { FastifyInstance } from 'fastify';
import type { Ctx } from '../context.js';
import { me } from '../auth.js';
import { assertAgentRole } from '../agents/shared.js';
import { runSalesInsights } from '../agents/sales-insights.js';
import { runStockAdvisor } from '../agents/stock-advisor.js';
import { runRetailerSupport } from '../agents/retailer-support.js';
import { buildReport } from '../agents/report-agent.js';
import { createReportEmailProvider, normalizeReportEmails } from '../adapters/report-email.js';
import { AppError } from '../errors.js';
import { audit } from '../audit.js';
import { requestId } from '../util.js';

const periodProps = {
  from: { type: 'string', format: 'date-time' },
  to: { type: 'string', format: 'date-time' },
  days: { type: 'integer', minimum: 1, maximum: 365 },
};

export async function agentRoutes(app: FastifyInstance, ctx: Ctx) {
  app.get('/agents', { preHandler: ctx.auth.requireRole('admin','brand','retailer','partner','rider','customer') }, async (req) => {
    const p = me(req);
    const common = ['sales-insights', 'stock-advisor', 'report-agent'];
    return { agents: p.role === 'retailer'
      ? [...common, 'retailer-support']
      : p.role === 'admin' || p.role === 'brand' ? common : [] };
  });

  app.post('/agents/sales-insights', {
    preHandler: ctx.auth.requireRole('admin','brand','retailer'),
    schema: { body: { type: 'object', additionalProperties: false, properties: periodProps } },
  }, async (req) => {
    const p = me(req); assertAgentRole(p, ['admin', 'brand', 'retailer']);
    return runSalesInsights({ ctx, principal: p }, (req.body ?? {}) as any);
  });

  app.post('/agents/stock-advisor', {
    preHandler: ctx.auth.requireRole('admin','brand','retailer'),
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
    preHandler: ctx.auth.requireRole('admin','brand','retailer'),
    schema: { body: { type: 'object', additionalProperties: false, properties: {
      period: { enum: ['daily', 'weekly'] },
      from: { type: 'string', format: 'date-time' },
      to: { type: 'string', format: 'date-time' },
    } } },
  }, async (req) => {
    const p = me(req); assertAgentRole(p, ['admin', 'brand', 'retailer']);
    return buildReport({ ctx, principal: p }, (req.body ?? {}) as any);
  });

  app.post('/admin/reports/test-email', {
    preHandler: ctx.auth.requireRole('admin'),
    schema: { body: { type: 'object', required: ['to'], additionalProperties: false,
      properties: {
        to: { type: 'string', format: 'email', maxLength: 254 },
        period: { enum: ['daily','weekly'] },
      } } },
  }, async (req) => {
    const principal = me(req);
    const body = req.body as { to: string; period?: 'daily'|'weekly' };
    const recipients = normalizeReportEmails([body.to]);
    if (recipients.length !== 1) throw new AppError('BAD_REQUEST','A valid email address is required.');
    const provider = createReportEmailProvider({
      provider: ctx.cfg.reportEmailProvider,
      smtpHost: ctx.cfg.smtpHost,
      smtpPort: ctx.cfg.smtpPort,
      smtpUser: ctx.cfg.smtpUser,
      smtpPass: ctx.cfg.smtpPass,
      emailFrom: ctx.cfg.emailFrom,
      resendApiKey: ctx.cfg.resendApiKey,
      resendFrom: ctx.cfg.reportFromEmail,
      resendReplyTo: ctx.cfg.reportReplyTo || undefined,
    });
    if (!provider) throw new AppError('NOT_CONFIGURED','Report email provider is not configured.',503);
    const report = await buildReport({ ctx, principal }, { period: body.period ?? 'daily' });
    const delivery = await provider.send({
      to: recipients[0],
      subject: 'Demora report delivery verification',
      text: [
        'Demora report delivery verification',
        `Period: ${report.report_period}`,
        `Generated: ${report.generated_at}`,
        `Data available: ${report.has_data ? 'yes' : 'no'}`,
        '',
        report.answer,
      ].join('\\n'),
    }, `demandly-admin-report-test-${requestId(req.headers)}`);
    await audit(ctx.db, principal.userId, 'report.email.test.sent', 'report', delivery.providerId, {
      provider: provider.name,
      recipient_domain: recipients[0].split('@')[1],
      has_data: report.has_data,
    });
    return {
      status: 'sent',
      provider: provider.name,
      provider_id: delivery.providerId,
      recipient_domain: recipients[0].split('@')[1],
      report_has_data: report.has_data,
    };
  });

}
