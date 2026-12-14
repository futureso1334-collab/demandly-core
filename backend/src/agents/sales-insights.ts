import type { AgentContext } from './shared.js';
import { parsePeriod, tenantScope, analyzeWithOpenAI } from './shared.js';

export async function runSalesInsights({ ctx, principal }: AgentContext, input: { from?: string; to?: string; days?: number }) {
  const period = parsePeriod(input);
  const scope = tenantScope(principal);
  const args = [period.from, period.to, scope.id];
  const filter = scope.sql;
  const base = `FROM sales s
    JOIN units u ON u.id = s.unit_id
    JOIN batches b ON b.id = u.batch_id
    JOIN products p ON p.id = b.product_id
    WHERE s.sold_at >= $1 AND s.sold_at < $2
      AND NOT EXISTS (SELECT 1 FROM sale_reversals sr WHERE sr.sale_id = s.id)
      AND ${filter}`;
  const [summary, products, daily] = await Promise.all([
    ctx.db.query(`SELECT count(*)::int AS sales_count,
      coalesce(sum(s.price_paise),0)::bigint AS gross_paise,
      coalesce(sum(s.retailer_paise),0)::bigint AS retailer_paise,
      coalesce(sum(s.platform_paise),0)::bigint AS platform_paise,
      coalesce(sum(s.brand_paise),0)::bigint AS brand_paise,
      count(DISTINCT s.retailer_id)::int AS active_retailers
      ${base}`, args),
    ctx.db.query(`SELECT p.id AS product_id,p.sku,p.name,p.currency_code,
      count(*)::int AS units_sold, sum(s.price_paise)::bigint AS gross_paise
      ${base} GROUP BY p.id,p.sku,p.name,p.currency_code
      ORDER BY gross_paise DESC,p.name LIMIT 10`, args),
    ctx.db.query(`SELECT date_trunc('day',s.sold_at)::date AS day,s.currency_code,
      count(*)::int AS sales_count,sum(s.price_paise)::bigint AS gross_paise
      ${base} GROUP BY 1,2 ORDER BY 1`, args),
  ]);
  const hasData = Number(summary.rows[0]?.sales_count ?? 0) > 0;
  const evidence = { period, summary: summary.rows[0], top_products: products.rows, daily: daily.rows };
  const ai = hasData ? await analyzeWithOpenAI(ctx, 'Sales Insights Agent',
    'Explain the observed sales performance for this period. Identify evidence-backed trends, top products, and practical next steps. Do not calculate profit because cost data was not queried.', evidence) : null;
  return {
    agent: 'sales-insights', period, has_data: hasData,
    answer: ai?.analysis ?? 'No sales records were found for the requested period.',
    ai_analysis: ai,
    data_points: summary.rows[0], summary: summary.rows[0], top_products: products.rows, daily: daily.rows,
    money_unit: 'paise', sources: ['sales', 'units', 'batches', 'products', 'sale_reversals'],
    note: 'All amounts are exact integer paise. Reversed sales are excluded. No estimates are used.',
  };
}
