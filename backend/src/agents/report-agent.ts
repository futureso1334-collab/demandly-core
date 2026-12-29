import type { AgentContext } from './shared.js';
import type { Principal } from '../auth.js';
import { analyzeWithOpenAI } from './shared.js';
import {
  createReportEmailProvider,
  normalizeReportEmails,
} from '../adapters/report-email.js';
import { runSalesInsights } from './sales-insights.js';
import { runStockAdvisor } from './stock-advisor.js';

export async function buildReport(
  { ctx, principal }: AgentContext,
  input: { period?: 'daily' | 'weekly'; from?: string; to?: string },
) {
  const days = input.period === 'weekly' ? 7 : 1;

  const [sales, stock] = await Promise.all([
    runSalesInsights(
      { ctx, principal },
      { from: input.from, to: input.to, days },
    ),
    runStockAdvisor({ ctx, principal }, { target_days: 14 }),
  ]);

  const hasData = sales.has_data || stock.has_data;

  const ai = hasData
    ? await analyzeWithOpenAI(
        ctx,
        'Demandly Report Agent',
        'Create an executive business report using only the supplied sales and stock agent outputs. Separate measured facts, backend-calculated estimates, and recommendations. Do not invent profit, costs, causes, or missing metrics.',
        { sales, stock },
      )
    : null;

  return {
    agent: 'report-agent',
    report_period: input.period ?? 'daily',
    has_data: hasData,
    answer:
      ai?.analysis ??
      'No sales or stock records are currently available for this report period.',
    ai_analysis: ai,
    generated_at: new Date().toISOString(),
    sales,
    stock,
    sources: [...sales.sources, ...stock.sources],
  };
}

type Tenant = {
  tenant_type: 'brand' | 'retailer' | 'admin';
  tenant_id: string;
  user_id: string;
};

type ReportJob = {
  id: number;
  report_kind: 'daily' | 'weekly';
  period_start: string;
  period_end: string;
  recipient: string;
  tenant_type: Tenant['tenant_type'];
  tenant_id: string;
  user_id: string;
  attempts: number;
};

type ResolvedRecipients = {
  to: string;
  bcc: string[];
};

/** Enqueue and deliver tenant-scoped daily/weekly email reports via Resend. */
export async function processScheduledReports(
  ctx: import('../context.js').Ctx,
  limit = 5,
) {
  const provider = createReportEmailProvider({
    provider: ctx.cfg.reportEmailProvider,
    resendApiKey: ctx.cfg.resendApiKey,
    resendFrom: ctx.cfg.reportFromEmail,
    resendReplyTo: ctx.cfg.reportReplyTo || undefined,
  });

  if (!provider) {
    await ctx.db.query(`
      UPDATE agent_report_deliveries
      SET status='not_configured',
          last_error='Resend report email configuration is missing',
          updated_at=now()
      WHERE status IN ('queued','failed')
        AND attempts < 5
        AND tenant_type IN ('brand','retailer','admin')
    `);

    ctx.log.warn(
      'Report email NOT_CONFIGURED: configure RESEND_API_KEY and REPORT_FROM_EMAIL',
    );

    return { queued: 0, sent: 0, status: 'NOT_CONFIGURED' as const };
  }

  // Resume jobs previously parked because email configuration was absent.
  await ctx.db.query(`
    UPDATE agent_report_deliveries
    SET status='queued',
        last_error=NULL,
        next_attempt_at=now(),
        updated_at=now()
    WHERE status='not_configured'
      AND attempts < 5
  `);

  const staleRecovery = await ctx.db.query(`
    UPDATE agent_report_deliveries
    SET status='failed',
        last_error='Recovered stale sending job',
        next_attempt_at=now(),
        updated_at=now()
    WHERE status='sending'
      AND updated_at < now()-interval '10 minutes'
  `);
  if ((staleRecovery.rowCount ?? 0) > 0) {
    ctx.log.error(`ALERT report_email_stale_sending_recovered count=${staleRecovery.rowCount}`);
  }

  const exhausted = await ctx.db.query<{ count: string }>(`
    SELECT count(*)::text AS count
    FROM agent_report_deliveries
    WHERE status='failed' AND attempts >= 5
      AND tenant_type IN ('brand','retailer','admin')
  `);
  const exhaustedCount = Number(exhausted.rows[0]?.count ?? 0);
  if (exhaustedCount > 0) {
    ctx.log.error(`ALERT report_email_exhausted_jobs count=${exhaustedCount}`);
  }

  const tenants = await loadReportTenants(ctx);
  const now = new Date();

  const local = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Kolkata',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(now);

  const [year, month, day] = local.split('-').map(Number);
  const todayUtc = new Date(Date.UTC(year, month - 1, day));
  const yesterday = new Date(todayUtc.getTime() - 86400000);

  const periods: {
    kind: 'daily' | 'weekly';
    start: string;
    end: string;
  }[] = [
    {
      kind: 'daily',
      start: dateOnly(yesterday),
      end: local,
    },
  ];

  if (todayUtc.getUTCDay() === 1) {
    periods.push({
      kind: 'weekly',
      start: dateOnly(new Date(todayUtc.getTime() - 7 * 86400000)),
      end: local,
    });
  }

  let queued = 0;

  for (const tenant of tenants) {
    let recipients: ResolvedRecipients | null;

    try {
      recipients = await resolveRecipients(ctx, tenant);
    } catch (error) {
      ctx.log.warn(
        `Report email recipient lookup failed for ${tenant.tenant_type} ${tenant.tenant_id}: ${safeError(error)}`,
      );
      continue;
    }

    if (!recipients) {
      ctx.log.warn(
        `Report email skipped: no verified active email for ${tenant.tenant_type} ${tenant.tenant_id}`,
      );
      continue;
    }

    const queueRecipient =
      tenant.tenant_type === 'admin'
        ? 'admin-broadcast'
        : recipients.to;

    for (const period of periods) {
      queued += await enqueueReportRow(
        ctx,
        tenant,
        period.kind,
        period.start,
        period.end,
        queueRecipient,
      );
    }
  }

  let sent = 0;

  for (let i = 0; i < limit; i++) {
    const job = await claimReportJob(ctx);
    if (!job) break;

    try {
      const recipients = await resolveRecipients(ctx, {
        tenant_type: job.tenant_type,
        tenant_id: job.tenant_id,
        user_id: job.user_id,
      });

      if (!recipients) {
        await ctx.db.query(
          `UPDATE agent_report_deliveries
           SET status='skipped',
               last_error='No verified active email at send time',
               updated_at=now()
           WHERE id=$1`,
          [job.id],
        );

        ctx.log.warn(
          `Report email skipped at send time: no verified email for ${job.tenant_type} ${job.tenant_id}`,
        );
        continue;
      }

      if (
        job.tenant_type !== 'admin' &&
        recipients.to !== job.recipient
      ) {
        await ctx.db.query(
          `UPDATE agent_report_deliveries
           SET recipient=$2,updated_at=now()
           WHERE id=$1`,
          [job.id, recipients.to],
        );

        job.recipient = recipients.to;
      }

      const principal = principalForJob(job);
      const from = `${job.period_start}T00:00:00+05:30`;
      const to = `${job.period_end}T00:00:00+05:30`;

      const report = await buildReport(
        { ctx, principal },
        {
          period: job.report_kind,
          from,
          to,
        },
      );

      const message = {
        to: recipients.to,
        ...(recipients.bcc.length ? { bcc: recipients.bcc } : {}),
        subject: `Demandly ${job.report_kind.toUpperCase()} Report - ${job.period_start} to ${job.period_end}`,
        text: reportEmailText(report, job),
        html: reportEmailHtml(report, job),
      };

      const delivery = await provider.send(
        message,
        `demandly-report-${job.id}`,
      );

      await ctx.db.query(
        `UPDATE agent_report_deliveries
         SET status='sent',
             provider_id=$2,
             sent_at=now(),
             last_error=NULL,
             updated_at=now()
         WHERE id=$1`,
        [job.id, delivery.providerId],
      );

      sent++;
    } catch (error) {
      const attempts = Number(job.attempts);
      const delayMinutes = Math.min(60, 2 ** attempts);
      const errorMessage = safeError(error);

      await ctx.db.query(
        `UPDATE agent_report_deliveries
         SET status='failed',
             last_error=$2,
             next_attempt_at=now()+($3::text || ' minutes')::interval,
             updated_at=now()
         WHERE id=$1`,
        [job.id, errorMessage, delayMinutes],
      );

      ctx.log.warn(
        `Scheduled report email failed for job ${job.id}: ${errorMessage}`,
      );
    }
  }

  return {
    queued,
    sent,
    status: 'PROCESSED' as const,
    provider: provider.name,
  };
}

async function loadReportTenants(
  ctx: import('../context.js').Ctx,
): Promise<Tenant[]> {
  const [brands, retailers, admins] = await Promise.all([
    ctx.db.query<{ id: string; user_id: string }>(
      `SELECT id,user_id
       FROM public.brands
       WHERE user_id IS NOT NULL
       ORDER BY id`,
    ),
    ctx.db.query<{ id: string; user_id: string }>(
      `SELECT id,user_id
       FROM public.retailers
       WHERE user_id IS NOT NULL
       ORDER BY id`,
    ),
    ctx.db.query<{ admin_id: string; email: string }>(
      `SELECT admin_id,email
       FROM public.get_admin_report_emails()
       ORDER BY admin_id`,
    ),
  ]);

  const tenants: Tenant[] = [
    ...brands.rows.map((row) => ({
      tenant_type: 'brand' as const,
      tenant_id: row.id,
      user_id: row.user_id,
    })),
    ...retailers.rows.map((row) => ({
      tenant_type: 'retailer' as const,
      tenant_id: row.id,
      user_id: row.user_id,
    })),
  ];

  // One shared admin report row per period, anchored to a real admin.
  const adminIds = [
    ...new Set(
      admins.rows
        .filter((row) => normalizeReportEmails([row.email]).length === 1)
        .map((row) => row.admin_id),
    ),
  ];

  if (adminIds.length > 0) {
    tenants.push({
      tenant_type: 'admin',
      tenant_id: adminIds[0],
      user_id: adminIds[0],
    });
  }

  return tenants;
}

async function resolveRecipients(
  ctx: import('../context.js').Ctx,
  tenant: Tenant,
): Promise<ResolvedRecipients | null> {
  if (tenant.tenant_type === 'admin') {
    const result = await ctx.db.query<{ admin_id: string; email: string }>(
      `SELECT admin_id,email
       FROM public.get_admin_report_emails()
       ORDER BY admin_id`,
    );

    const emails = normalizeReportEmails(
      result.rows.map((row) => row.email),
    );

    if (emails.length === 0) return null;

    return {
      to: emails[0],
      bcc: emails.slice(1),
    };
  }

  const result =
    tenant.tenant_type === 'brand'
      ? await ctx.db.query<{ email: string | null }>(
          `SELECT public.get_brand_report_email($1) AS email`,
          [tenant.tenant_id],
        )
      : await ctx.db.query<{ email: string | null }>(
          `SELECT public.get_retailer_report_email($1) AS email`,
          [tenant.tenant_id],
        );

  const emails = normalizeReportEmails([
    result.rows[0]?.email,
  ]);

  if (emails.length !== 1) return null;

  return {
    to: emails[0],
    bcc: [],
  };
}

async function enqueueReportRow(
  ctx: import('../context.js').Ctx,
  tenant: Tenant,
  kind: 'daily' | 'weekly',
  start: string,
  end: string,
  recipient: string,
): Promise<number> {
  const sql =
    tenant.tenant_type === 'admin'
      ? `INSERT INTO agent_report_deliveries
           (report_kind,tenant_type,tenant_id,period_start,period_end,recipient)
         VALUES($1,'admin',$2,$3,$4,$5)
         ON CONFLICT(report_kind,period_start,period_end)
         WHERE tenant_type='admin'
         DO NOTHING
         RETURNING id`
      : `INSERT INTO agent_report_deliveries
           (report_kind,tenant_type,tenant_id,period_start,period_end,recipient)
         VALUES($1,$2,$3,$4,$5,$6)
         ON CONFLICT(report_kind,tenant_type,tenant_id,period_start,period_end)
         WHERE tenant_type IN ('brand','retailer')
         DO UPDATE SET
           status='queued',
           recipient=EXCLUDED.recipient,
           last_error=NULL,
           next_attempt_at=now()
         WHERE agent_report_deliveries.status='skipped'
         RETURNING id`;

  const params =
    tenant.tenant_type === 'admin'
      ? [kind, tenant.tenant_id, start, end, recipient]
      : [
          kind,
          tenant.tenant_type,
          tenant.tenant_id,
          start,
          end,
          recipient,
        ];

  const result = await ctx.db.query(sql, params);
  return result.rowCount ?? result.rows.length;
}

async function claimReportJob(
  ctx: import('../context.js').Ctx,
): Promise<ReportJob | null> {
  return ctx.db.tx(async (connection) => {
    const result = await connection.query<ReportJob>(
      `SELECT
         d.id,
         d.report_kind,
         d.period_start,
         d.period_end,
         d.recipient,
         d.tenant_type,
         d.tenant_id,
         d.attempts,
         CASE
           WHEN d.tenant_type='brand' THEN b.user_id
           WHEN d.tenant_type='retailer' THEN rt.user_id
           ELSE d.tenant_id
         END AS user_id
       FROM agent_report_deliveries d
       LEFT JOIN public.brands b
         ON d.tenant_type='brand' AND b.id=d.tenant_id
       LEFT JOIN public.retailers rt
         ON d.tenant_type='retailer' AND rt.id=d.tenant_id
       WHERE d.status IN ('queued','failed')
         AND d.attempts < 5
         AND d.next_attempt_at <= now()
         AND d.tenant_type IN ('brand','retailer','admin')
         AND d.tenant_id IS NOT NULL
       ORDER BY d.next_attempt_at,d.id
       LIMIT 1
       FOR UPDATE OF d SKIP LOCKED`,
    );

    const job = result.rows[0];
    if (!job) return null;

    await connection.query(
      `UPDATE agent_report_deliveries
       SET status='sending',
           attempts=attempts+1,
           updated_at=now()
       WHERE id=$1`,
      [job.id],
    );

    return {
      ...job,
      attempts: Number(job.attempts) + 1,
    };
  });
}

function principalForJob(job: ReportJob): Principal {
  if (job.tenant_type === 'brand') {
    return {
      userId: job.user_id,
      role: 'brand',
      brandId: job.tenant_id,
    };
  }

  if (job.tenant_type === 'retailer') {
    return {
      userId: job.user_id,
      role: 'retailer',
      retailerId: job.tenant_id,
    };
  }

  return {
    userId: job.user_id,
    role: 'admin',
  };
}

function reportEmailText(
  report: Awaited<ReturnType<typeof buildReport>>,
  job: ReportJob,
): string {
  return [
    `Demandly ${job.report_kind.toUpperCase()} BUSINESS REPORT`,
    `Period: ${job.period_start} to ${job.period_end}`,
    '',
    report.answer,
    '',
    `Data available: ${report.has_data ? 'Yes' : 'No'}`,
    `Generated at: ${report.generated_at}`,
    '',
    'This report was generated by Demandly using the available Sales Insights and Stock Advisor results.',
    'Please open Demandly to review the underlying data and recommendations.',
  ].join('\n');
}

function reportEmailHtml(
  report: Awaited<ReturnType<typeof buildReport>>,
  job: ReportJob,
): string {
  const answer = escapeHtml(report.answer).replace(/\\n/g, '<br>');
  const period = escapeHtml(`${job.period_start} to ${job.period_end}`);
  const generatedAt = escapeHtml(report.generated_at);
  const status = report.has_data ? 'Yes' : 'No';

  return `<!doctype html>
<html lang="en">
  <body style="margin:0;background:#F5F3EE;color:#202523;font-family:Arial,sans-serif;">
    <main style="max-width:680px;margin:32px auto;padding:32px;background:#FFFEFC;border:1px solid #E3DED4;border-radius:12px;">
      <header style="padding-bottom:20px;border-bottom:1px solid #E3DED4;">
        <div style="font-size:28px;font-weight:700;letter-spacing:-1px;color:#202523;">Demandly<span style="color:#2E7773;">.</span></div>
        <div style="margin-top:6px;color:#68716B;font-size:12px;letter-spacing:1.4px;">BUSINESS REPORT</div>
      </header>
      <h1 style="margin:28px 0 8px;font-size:24px;line-height:1.3;">${job.report_kind.toUpperCase()} report</h1>
      <p style="margin:0 0 24px;color:#68716B;">Period: ${period}</p>
      <section style="font-size:15px;line-height:1.65;">${answer}</section>
      <div style="margin-top:28px;padding:16px;background:#F5F3EE;border-radius:8px;color:#515B55;font-size:13px;line-height:1.6;">
        Data available: ${status}<br>
        Generated at: ${generatedAt}
      </div>
      <footer style="margin-top:24px;padding-top:16px;border-top:1px solid #E3DED4;color:#68716B;font-size:12px;line-height:1.5;">
        Generated by Demandly using available Sales Insights and Stock Advisor results.
      </footer>
    </main>
  </body>
</html>`;
}

function escapeHtml(value: string): string {
  return value.replace(/[&<>"']/g, (character) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  })[character] ?? character);
}

function safeError(error: unknown): string {
  const message =
    error instanceof Error ? error.message : String(error);

  return message
    .replace(
      /(authkey|token|password|secret)\s*[:=]\s*\S+/gi,
      '$1=[redacted]',
    )
    .slice(0, 500);
}

function dateOnly(date: Date): string {
  return date.toISOString().slice(0, 10);
}
