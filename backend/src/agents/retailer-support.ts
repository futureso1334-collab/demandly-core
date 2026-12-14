import type { AgentContext } from './shared.js';
import { AppError } from '../errors.js';
import { analyzeWithOpenAI } from './shared.js';

export async function runRetailerSupport({ ctx, principal }: AgentContext, input: { order_id?: string; limit?: number }) {
  if (principal.role !== 'retailer' || !principal.retailerId) {
    throw new AppError('NOT_ALLOWED', 'Retailer Support is available only to an authenticated retailer.');
  }
  const limit = Math.min(50, Math.max(1, Number(input.limit ?? 10) || 10));
  const orders = await ctx.db.query(`SELECT o.id,o.status,o.fulfilment,o.total_paise,o.currency_code,o.created_at,
    count(oi.id)::int AS item_count
    FROM orders o LEFT JOIN order_items oi ON oi.order_id=o.id
    WHERE o.retailer_id=$1 AND ($2::uuid IS NULL OR o.id=$2)
    GROUP BY o.id ORDER BY o.created_at DESC LIMIT $3`, [principal.retailerId, input.order_id ?? null, limit]);
  const settlements = await ctx.db.query(`SELECT id,amount_paise,currency_code,status,created_at,confirmed_at
    FROM settlements WHERE party='retailer' AND party_id=$1
    ORDER BY created_at DESC LIMIT 20`, [principal.retailerId]);
  const hasData = orders.rows.length > 0 || settlements.rows.length > 0;
  const evidence = { orders: orders.rows, settlements: settlements.rows };
  const ai = hasData ? await analyzeWithOpenAI(ctx, 'Retailer Support Agent',
    'Summarize the retailer\'s actual recent orders and settlement records. Explain statuses using only the supplied fields. If a specific status or reason is not present, say it is not available. Do not promise refunds, cancellations, or payment changes.', evidence) : null;
  return { agent: 'retailer-support', has_data: hasData,
    answer: ai?.analysis ?? 'No order or payment records were found for this retailer in the database.',
    ai_analysis: ai,
    data_points: { orders: orders.rows.length, payment_records: settlements.rows.length },
    orders: orders.rows, payments: settlements.rows,
    sources: ['orders', 'order_items', 'settlements'],
    privacy: 'All records are filtered by retailer_id from the verified access token; client-supplied retailer IDs are ignored.',
    escalation: 'If the requested information is not present, escalate to a human support operator. This agent cannot cancel orders, issue refunds, or change payment status.',
  };
}
