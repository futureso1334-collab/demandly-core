import type { AgentContext } from './shared.js';
import { AppError } from '../errors.js';
import { analyzeWithOpenAI } from './shared.js';

export async function runStockAdvisor({ ctx, principal }: AgentContext, input: { retailer_id?: string; target_days?: number }) {
  const targetDays = Math.min(60, Math.max(7, Number(input.target_days ?? 14) || 14));
  let retailerId: string | null = null;
  let brandId: string | null = null;
  if (principal.role === 'retailer') {
    if (!principal.retailerId) throw new AppError('NOT_ALLOWED', 'This retailer account is not linked to a retailer record.');
    retailerId = principal.retailerId;
  } else if (principal.role === 'brand') {
    if (!principal.brandId) throw new AppError('NOT_ALLOWED', 'This brand account is not linked to a brand record.');
    brandId = principal.brandId;
  } else if (principal.role !== 'admin') {
    throw new AppError('NOT_ALLOWED', 'Your role cannot use Stock Advisor.');
  }
  if (principal.role === 'admin' && input.retailer_id) retailerId = input.retailer_id;

  const rows = await ctx.db.query(`WITH stock AS (
    SELECT p.id AS product_id,p.sku,p.name,p.moq,p.brand_id,
      u.retailer_id,
      count(*) FILTER (WHERE u.status='at_retailer')::int AS stock_units,
      count(*) FILTER (WHERE u.status='at_retailer' AND b.expiry_date IS NOT NULL
        AND b.expiry_date <= CURRENT_DATE + 14)::int AS expiring_14d,
      min(b.expiry_date) FILTER (WHERE u.status='at_retailer' AND b.expiry_date IS NOT NULL) AS next_expiry_date
    FROM products p JOIN batches b ON b.product_id=p.id
    JOIN units u ON u.batch_id=b.id
    WHERE p.active=true
      AND ($1::uuid IS NULL OR u.retailer_id=$1)
      AND ($2::uuid IS NULL OR p.brand_id=$2)
    GROUP BY p.id,p.sku,p.name,p.moq,p.brand_id,u.retailer_id
  ), velocity AS (
    SELECT p.id AS product_id,s.retailer_id,count(*)::numeric / 30 AS avg_daily_sales
    FROM sales s JOIN units u ON u.id=s.unit_id
    JOIN batches b ON b.id=u.batch_id JOIN products p ON p.id=b.product_id
    WHERE s.sold_at >= now()-interval '30 days'
      AND NOT EXISTS (SELECT 1 FROM sale_reversals sr WHERE sr.sale_id=s.id)
      AND ($1::uuid IS NULL OR s.retailer_id=$1)
      AND ($2::uuid IS NULL OR p.brand_id=$2)
    GROUP BY p.id,s.retailer_id
  )
  SELECT st.product_id,st.sku,st.name,st.moq,st.retailer_id,st.next_expiry_date,
    st.stock_units,st.expiring_14d,
    coalesce(v.avg_daily_sales,0)::numeric AS avg_daily_sales
  FROM stock st LEFT JOIN velocity v ON v.product_id=st.product_id AND v.retailer_id IS NOT DISTINCT FROM st.retailer_id
  ORDER BY st.expiring_14d DESC,st.stock_units ASC,st.name`, [retailerId, brandId]);

  const items = rows.rows.map((x: any) => {
    const daily = Number(x.avg_daily_sales);
    const stock = Number(x.stock_units);
    const daysLeft = daily > 0 ? Math.floor(stock / daily) : null;
    const targetStock = Math.ceil(daily * targetDays);
    const rawReorder = Math.max(0, targetStock - stock);
    const moq = Math.max(1, Number(x.moq) || 1);
    const reorder = rawReorder > 0 ? Math.ceil(rawReorder / moq) * moq : 0;
    return { ...x, avg_daily_sales: daily, estimated_days_remaining: daysLeft,
      reorder_quantity: reorder,
      priority: Number(x.expiring_14d) > 0 ? 'expiry-risk' : daysLeft !== null && daysLeft <= 7 ? 'critical' : daysLeft !== null && daysLeft <= 14 ? 'warning' : 'normal' };
  });
  const hasData = items.length > 0;
  const ai = hasData ? await analyzeWithOpenAI(ctx, 'Stock Advisor Agent',
    `Review the live inventory evidence and reorder calculations for a ${targetDays}-day stock-cover target. Highlight urgent stockouts, expiry risk, and reorder quantities already calculated by the backend. Do not invent suppliers, lead times, purchase orders, or stock movements.`, { target_days: targetDays, items }) : null;
  return { agent: 'stock-advisor', target_days: targetDays, has_data: hasData,
    answer: ai?.analysis ?? 'No inventory records were found in the database.',
    ai_analysis: ai,
    data_points: { products_analyzed: items.length, critical: items.filter((x: any) => x.priority === 'critical').length,
      expiry_risk: items.filter((x: any) => x.priority === 'expiry-risk').length },
    items, sources: ['products', 'batches', 'units', 'sales', 'sale_reversals'],
    policy: 'Reorder quantity targets the selected days of cover, rounded up to product MOQ. Critical means estimated stock cover <= 7 days. Expiry risk means units expire within 14 days. These are advisory thresholds, not configured stock limits.',
  };
}
