import { loadConfig } from './config.js';
import { buildApp } from './app.js';
import { runScheduledJobs } from './outbox.js';

const cfg = loadConfig();
const { app, ctx } = await buildApp({ cfg });
ctx.log.info(JSON.stringify({
  event: 'runtime_integrations',
  sms_provider: cfg.smsProvider,
  msg91_configured: Boolean(cfg.msg91AuthKey && cfg.msg91OtpTemplateId),
  report_email_provider: cfg.reportEmailProvider,
  report_email_configured: cfg.reportEmailProvider === 'resend' && Boolean(cfg.resendApiKey && cfg.reportFromEmail),
  razorpay_mode: cfg.razorpayMode,
  mock_payments_enabled: cfg.allowMockPayments,
  cors_origin_count: cfg.corsOrigins.length,
  cors_origins: cfg.corsOrigins,
}));
const dbIdentity = await ctx.db.query<{ role: string }>('SELECT current_user AS role');
const runtimeRole = dbIdentity.rows[0]?.role ?? 'unknown';
ctx.log.info(JSON.stringify({ event: 'database_identity', role: runtimeRole }));
if (cfg.nodeEnv === 'production' && runtimeRole === 'postgres') {
  await app.close();
  throw new Error('Production DATABASE_URL must use the least-privilege demandly_api role, not postgres.');
}
await app.listen({ host: cfg.host, port: cfg.port });

// Run one scheduler pass at a time. On shutdown, drain the in-flight pass
// before Fastify closes the database pool; otherwise a job can query a pool
// after pool.end() has been called.
let stopping = false;
let activeRun: Promise<void> | null = null;

const runJobs = () => {
  if (stopping || activeRun) return;
  activeRun = runScheduledJobs(ctx)
    .then(() => undefined)
    .catch((error) => {
      ctx.log.error({ job: 'scheduler', error: String(error) });
    })
    .finally(() => {
      activeRun = null;
    });
};

const jobsInterval = Math.max(
  5000,
  Math.min(300000, Number(process.env.JOBS_INTERVAL_MS ?? 30000) || 30000),
);
const jobs = setInterval(runJobs, jobsInterval);
runJobs();

const stop = async () => {
  if (stopping) return;
  stopping = true;
  clearInterval(jobs);
  if (activeRun) await activeRun;
  await app.close();
  process.exit(0);
};

process.on('SIGTERM', () => { void stop(); });
process.on('SIGINT', () => { void stop(); });
