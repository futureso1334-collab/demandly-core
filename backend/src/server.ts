import { loadConfig } from './config.js';
import { buildApp } from './app.js';
import { runScheduledJobs } from './outbox.js';

const cfg = loadConfig();
const { app, ctx } = await buildApp({ cfg });
await app.listen({ host: cfg.host, port: cfg.port });
// A starter in-process scheduler. Outbox/callback claims use SKIP LOCKED; use a dedicated scheduler in production.
const jobsInterval = Math.max(5000, Math.min(300000, Number(process.env.JOBS_INTERVAL_MS ?? 30000) || 30000));
const jobs = setInterval(() => { void runScheduledJobs(ctx); }, jobsInterval);
void runScheduledJobs(ctx);
const stop = async () => { clearInterval(jobs); await app.close(); process.exit(0); };
process.on('SIGTERM', stop);
process.on('SIGINT', stop);
void ctx;
