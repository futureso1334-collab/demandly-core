import type { FastifyInstance } from 'fastify';
import type { Ctx } from '../context.js';
import { me } from '../auth.js';

export async function brandRoutes(app: FastifyInstance, ctx: Ctx) {
  app.get('/brand/dashboard', { preHandler: ctx.auth.requireRole('brand') }, async (req) => {
    const bid = me(req).brandId!;
    const notReversed = `NOT EXISTS (SELECT 1 FROM sale_reversals v WHERE v.sale_id = s.id)`;
    const [stocked, sold, byProduct, byPin] = await Promise.all([
      ctx.db.query<{ n: number }>(
        `SELECT count(*)::int AS n FROM units u JOIN batches b ON b.id=u.batch_id JOIN products p ON p.id=b.product_id
          WHERE p.brand_id=$1 AND u.status='at_retailer'`, [bid]),
      ctx.db.query<{ n: number }>(
        `SELECT count(*)::int AS n FROM sales s JOIN units u ON u.id=s.unit_id JOIN batches b ON b.id=u.batch_id JOIN products p ON p.id=b.product_id
          WHERE p.brand_id=$1 AND s.sold_at > now() - interval '7 days' AND ${notReversed}`, [bid]),
      ctx.db.query(
        `SELECT p.id AS product_id, p.sku, p.name,
                count(*) FILTER (WHERE u.status='at_retailer')::int AS stocked_units,
                count(s.id) FILTER (WHERE s.sold_at > now() - interval '7 days' AND ${notReversed})::int AS sold_7d
           FROM products p LEFT JOIN batches b ON b.product_id=p.id LEFT JOIN units u ON u.batch_id=b.id LEFT JOIN sales s ON s.unit_id=u.id
          WHERE p.brand_id=$1 GROUP BY p.id ORDER BY sold_7d DESC, p.name`, [bid]),
      ctx.db.query(
        `SELECT r.pincode,
                count(*) FILTER (WHERE u.status='at_retailer')::int AS stocked_units,
                count(s.id) FILTER (WHERE s.sold_at > now() - interval '7 days' AND ${notReversed})::int AS sold_7d
           FROM units u JOIN batches b ON b.id=u.batch_id JOIN products p ON p.id=b.product_id
           JOIN retailers r ON r.id=u.retailer_id LEFT JOIN sales s ON s.unit_id=u.id
          WHERE p.brand_id=$1 GROUP BY r.pincode ORDER BY sold_7d DESC, r.pincode`, [bid]),
    ]);
    return { stocked_units: stocked.rows[0].n, sold_7d: sold.rows[0].n, by_product: byProduct.rows, by_pincode: byPin.rows };
  });
}
