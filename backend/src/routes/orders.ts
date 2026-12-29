import type { FastifyInstance } from 'fastify';
import { randomUUID } from 'node:crypto';
import type { Ctx } from '../context.js';
import type { Queryable } from '../db.js';
import { me } from '../auth.js';
import { AppError } from '../errors.js';
import { newOtpCode, otpHash } from '../crypto.js';
import { requestId } from '../util.js';

const uuid = { type: 'string', format: 'uuid' } as const;
const itemSchema = {
  type: 'array', minItems: 1, maxItems: 50,
  items: { type: 'object', required: ['product_id', 'quantity'], additionalProperties: false,
    properties: { product_id: uuid, quantity: { type: 'integer', minimum: 1, maximum: 50 } } },
} as const;

type CartItem = { product_id: string; quantity: number };
type OrderResult = { order_id: string; total_paise: number };

async function ensureActiveRider(ctx: Ctx, userId: string) {
  const r = await ctx.db.query<{ active: boolean }>('SELECT active FROM riders WHERE user_id=$1',[userId]);
  if (!r.rows[0]?.active) throw new AppError('NOT_ALLOWED','Rider account is awaiting operations approval.');
}

async function addEvent(
  db: Queryable, orderId: string, actorId: string, from: string | null, to: string, note?: string,
) {
  await db.query(
    `INSERT INTO order_fulfillment_events(order_id,actor_user_id,from_status,to_status,note)
     VALUES($1,$2,$3,$4,$5)`,
    [orderId, actorId, from, to, note ?? null],
  );
}

export async function orderRoutes(app: FastifyInstance, ctx: Ctx) {
  // Customer storefront: only active products with sellable stock at an approved retailer.
  app.get('/customer/retailers', { preHandler: ctx.auth.requireRole('customer') }, async () => {
    const r = await ctx.db.query(
      `SELECT r.id,r.shop_name,r.city,r.pincode,count(DISTINCT p.id)::int AS products_available
         FROM retailers r
         JOIN units u ON u.retailer_id=r.id AND u.status='at_retailer'
         JOIN batches b ON b.id=u.batch_id
         JOIN products p ON p.id=b.product_id AND p.active=true
         JOIN brands br ON br.id=p.brand_id AND br.status='approved'
        WHERE r.status='approved'
          AND (b.expiry_date IS NULL OR b.expiry_date > current_date)
          AND NOT EXISTS (SELECT 1 FROM order_items oi WHERE oi.unit_id=u.id AND oi.status='reserved')
        GROUP BY r.id ORDER BY r.city NULLS LAST,r.shop_name`,
    );
    return { items: r.rows };
  });

  app.get('/customer/catalog', {
    preHandler: ctx.auth.requireRole('customer'),
    schema: { querystring: { type: 'object', required: ['retailer_id'], additionalProperties: false,
      properties: { retailer_id: uuid } } },
  }, async (req) => {
    const retailerId = (req.query as { retailer_id: string }).retailer_id;
    const r = await ctx.db.query(
      `SELECT p.id AS product_id,p.brand_id,br.name AS brand_name,p.sku,p.name,p.image_url,
              p.mrp_paise,p.currency_code,count(u.id)::int AS available_quantity
         FROM retailers rt
         JOIN units u ON u.retailer_id=rt.id AND u.status='at_retailer'
         JOIN batches b ON b.id=u.batch_id
         JOIN products p ON p.id=b.product_id AND p.active=true
         JOIN brands br ON br.id=p.brand_id AND br.status='approved'
        WHERE rt.id=$1 AND rt.status='approved'
          AND (b.expiry_date IS NULL OR b.expiry_date > current_date)
          AND NOT EXISTS (SELECT 1 FROM order_items oi WHERE oi.unit_id=u.id AND oi.status='reserved')
        GROUP BY p.id,br.name ORDER BY p.name LIMIT 200`,
      [retailerId],
    );
    return { retailer_id: retailerId, items: r.rows };
  });

  app.get('/customer/cart', { preHandler: ctx.auth.requireRole('customer') }, async (req) => {
    const customerId = me(req).userId;
    const r = await ctx.db.query(
      `SELECT c.retailer_id,rt.shop_name,i.product_id,p.name,p.image_url,p.mrp_paise,
              i.quantity,(i.quantity*p.mrp_paise)::bigint AS line_total_paise
         FROM customer_carts c JOIN retailers rt ON rt.id=c.retailer_id
         LEFT JOIN customer_cart_items i ON i.customer_user_id=c.customer_user_id
         LEFT JOIN products p ON p.id=i.product_id
        WHERE c.customer_user_id=$1 ORDER BY p.name`,
      [customerId],
    );
    return { retailer_id: r.rows[0]?.retailer_id ?? null, retailer_name: r.rows[0]?.shop_name ?? null,
      items: r.rows.filter(x => x.product_id), total_paise: r.rows.reduce((n, x) => n + Number(x.line_total_paise ?? 0), 0) };
  });

  app.post('/customer/cart', {
    preHandler: ctx.auth.requireRole('customer'),
    schema: { body: { type: 'object', required: ['retailer_id','items'], additionalProperties: false,
      properties: { retailer_id: uuid, items: itemSchema } } },
  }, async (req) => {
    const customerId = me(req).userId;
    const b = req.body as { retailer_id: string; items: CartItem[] };
    const unique = new Map<string, number>();
    for (const item of b.items) unique.set(item.product_id, (unique.get(item.product_id) ?? 0) + item.quantity);
    if ([...unique.values()].some(q => q > 50)) throw new AppError('BAD_REQUEST', 'Maximum quantity per product is 50.');
    return ctx.db.tx(async (c) => {
      const retailer = await c.query<{ user_id: string }>(
        `SELECT user_id FROM retailers WHERE id=$1 AND status='approved' FOR UPDATE`, [b.retailer_id],
      );
      if (!retailer.rows[0]) throw new AppError('NOT_FOUND', 'Approved retailer not found.');
      for (const [productId, quantity] of unique) {
        const stock = await c.query<{ available: number }>(
          `SELECT count(*)::int AS available FROM units u JOIN batches ba ON ba.id=u.batch_id
             JOIN products p ON p.id=ba.product_id JOIN brands br ON br.id=p.brand_id
            WHERE u.retailer_id=$1 AND p.id=$2 AND p.active AND br.status='approved'
              AND u.status='at_retailer'
              AND (ba.expiry_date IS NULL OR ba.expiry_date > current_date)
              AND NOT EXISTS (SELECT 1 FROM order_items oi WHERE oi.unit_id=u.id AND oi.status='reserved')`,
          [b.retailer_id, productId],
        );
        if (Number(stock.rows[0]?.available ?? 0) < quantity) throw new AppError('OUT_OF_STOCK', 'Requested quantity is not available.');
      }
      await c.query(
        `INSERT INTO customer_carts(customer_user_id,retailer_id) VALUES($1,$2)
         ON CONFLICT(customer_user_id) DO UPDATE SET retailer_id=excluded.retailer_id,updated_at=now()`,
        [customerId, b.retailer_id],
      );
      await c.query('DELETE FROM customer_cart_items WHERE customer_user_id=$1', [customerId]);
      for (const [productId, quantity] of unique) {
        await c.query(
          `INSERT INTO customer_cart_items(customer_user_id,product_id,quantity) VALUES($1,$2,$3)`,
          [customerId, productId, quantity],
        );
      }
      return { ok: true, item_count: [...unique.values()].reduce((n, x) => n + x, 0) };
    });
  });

  app.delete('/customer/cart', { preHandler: ctx.auth.requireRole('customer') }, async (req) => {
    await ctx.db.query('DELETE FROM customer_carts WHERE customer_user_id=$1', [me(req).userId]);
    return { ok: true };
  });

  app.post('/customer/checkout', {
    preHandler: ctx.auth.requireRole('customer'),
    schema: { body: { type: 'object', required: ['fulfilment'], additionalProperties: false,
      properties: { fulfilment: { enum: ['pickup','delivery'] }, delivery_address: { type: 'string', minLength: 8, maxLength: 500 } } } },
  }, async (req, reply) => {
    const customerId = me(req).userId;
    const rid = requestId(req.headers);
    const prior = await ctx.db.query<{ id: string; order_id: string; provider_order_id: string | null; amount_paise: number; status: string }>(
      `SELECT p.id,p.order_id,CASE WHEN p.status IN ('initializing','creating') THEN NULL ELSE p.provider_order_id END AS provider_order_id,p.amount_paise,p.status FROM order_payments p
        JOIN orders o ON o.id=p.order_id WHERE p.request_id=$1 AND o.customer_user_id=$2`, [rid, customerId],
    );
    if (prior.rows[0]) return reply.code(prior.rows[0].status === 'initializing' || prior.rows[0].status === 'creating' ? 202 : 200).send({ order_id: prior.rows[0].order_id,
      total_paise: prior.rows[0].amount_paise, payment: prior.rows[0],
      payment_url: prior.rows[0].status === 'pending' ? ctx.gateway.paymentUrl(prior.rows[0].id) : null,
      mode: ctx.cfg.razorpayMode, idempotent: true });
    const b = req.body as { fulfilment: 'pickup'|'delivery'; delivery_address?: string };
    if (b.fulfilment === 'delivery' && !b.delivery_address?.trim()) {
      throw new AppError('BAD_REQUEST', 'delivery_address is required for delivery.');
    }
    const customer = await ctx.db.query<{ email: string | null }>('SELECT email FROM users WHERE id=$1 AND role=\'customer\'', [customerId]);
    if (!customer.rows[0]) throw new AppError('NOT_ALLOWED', 'Customer account is unavailable.');
    const cart = await ctx.db.query<{ retailer_id: string; items: { product_id: string; qty: number }[] }>(
      `SELECT c.retailer_id,coalesce(jsonb_agg(jsonb_build_object('product_id',i.product_id,'qty',i.quantity))
        FILTER(WHERE i.product_id IS NOT NULL),'[]'::jsonb) AS items
       FROM customer_carts c LEFT JOIN customer_cart_items i ON i.customer_user_id=c.customer_user_id
       WHERE c.customer_user_id=$1 GROUP BY c.retailer_id`, [customerId],
    );
    const row = cart.rows[0];
    if (!row || !row.items?.length) throw new AppError('BAD_REQUEST', 'Your cart is empty.');
    if (b.fulfilment === 'delivery' && (!customer.rows[0].email || !ctx.emailOtp)) {
      throw new AppError('NOT_CONFIGURED', 'Delivery verification email is not configured for this account.', 503);
    }
    const otp = newOtpCode();
    const codeHash = otpHash(ctx.cfg.otpSecret, customer.rows[0].email ?? customerId, otp);
    const placed = await ctx.db.tx(async (c) => {
      const r = await c.query<{ result: OrderResult }>(
        'SELECT place_order($1,$2,$3,$4,$5,$6::jsonb,$7) AS result',
        [rid, customerId, row.retailer_id, b.fulfilment, b.delivery_address?.trim() ?? null, JSON.stringify(row.items), codeHash],
      );
      const result = r.rows[0].result;
      const retailer = await c.query<{ user_id: string }>('SELECT user_id FROM retailers WHERE id=$1', [row.retailer_id]);
      await c.query(
        `INSERT INTO order_fulfillment(order_id,retailer_user_id,status)
         VALUES($1,$2,'awaiting_payment') ON CONFLICT(order_id) DO NOTHING`,
        [result.order_id, retailer.rows[0].user_id],
      );
      await c.query(
        `INSERT INTO order_fulfillment_events(order_id,actor_user_id,to_status,note)
         VALUES($1,$2,'awaiting_payment','Order created; awaiting payment')`,
        [result.order_id, customerId],
      );
      await c.query(
        `INSERT INTO order_payments(order_id,request_id,provider,provider_order_id,amount_paise,currency_code,status)
         VALUES($1,$2,'razorpay',$3,$4,$5,'initializing') ON CONFLICT(request_id) DO NOTHING`,
        [result.order_id,rid,`initializing:${rid}`,result.total_paise,ctx.cfg.defaultCurrency],
      );
      await c.query('DELETE FROM customer_carts WHERE customer_user_id=$1', [customerId]);
      return result;
    });

    const claim = await ctx.db.tx(async (c) => {
      const p = await c.query<{ id: string; status: string }>(
        `SELECT id,status FROM order_payments WHERE request_id=$1 FOR UPDATE`, [rid],
      );
      if (!p.rows[0]) throw new AppError('NOT_FOUND', 'Payment initialization record was not created.');
      if (p.rows[0].status === 'pending') return { claimed: false, status: 'pending' };
      if (p.rows[0].status === 'captured' || p.rows[0].status === 'failed') return { claimed: false, status: p.rows[0].status };
      const stale = await c.query<{ stale: boolean }>(
        `SELECT updated_at < now()-interval '2 minutes' AS stale FROM order_payments WHERE id=$1`, [p.rows[0].id],
      );
      if (p.rows[0].status === 'creating' && !stale.rows[0]?.stale) return { claimed: false, status: 'creating' };
      await c.query(`UPDATE order_payments SET status='creating',updated_at=now() WHERE id=$1`, [p.rows[0].id]);
      return { claimed: true, status: 'creating' };
    });
    if (!claim.claimed) {
      const current = await ctx.db.query<{ id: string; order_id: string; amount_paise: number; provider_order_id: string | null; status: string }>(
        `SELECT id,order_id,amount_paise,CASE WHEN status IN ('initializing','creating') THEN NULL ELSE provider_order_id END AS provider_order_id,status
           FROM order_payments WHERE request_id=$1`, [rid],
      );
      return reply.code(claim.status === 'creating' || claim.status === 'initializing' ? 202 : 200).send({
        order_id: current.rows[0].order_id, total_paise: current.rows[0].amount_paise,
        payment: current.rows[0], payment_url: current.rows[0].status === 'pending' ? ctx.gateway.paymentUrl(current.rows[0].id) : null,
        mode: ctx.cfg.razorpayMode, idempotent: true,
      });
    }

    let providerOrder: { order_id: string };
    try {
      providerOrder = await ctx.gateway.createOrder({
        amount_paise: Number(placed.total_paise), currency: ctx.cfg.defaultCurrency, receipt: placed.order_id,
      });
      await ctx.db.query(
        `UPDATE order_payments SET provider_order_id=$2,status='pending',updated_at=now()
          WHERE request_id=$1 AND status='creating'`,
        [rid, providerOrder.order_id],
      );
      if (b.fulfilment === 'delivery' && customer.rows[0].email && ctx.emailOtp) {
        await ctx.emailOtp.sendOtp(customer.rows[0].email, otp);
      }
    } catch (error) {
      await ctx.db.tx(async (c) => {
        await c.query('SELECT cancel_order($1,$2)', [randomUUID(), placed.order_id]);
        await c.query(`UPDATE order_fulfillment SET status='cancelled',updated_at=now() WHERE order_id=$1`, [placed.order_id]);
        await c.query(`UPDATE order_payments SET status='failed',failure_code='CHECKOUT_SETUP_FAILED',updated_at=now() WHERE request_id=$1 AND status IN ('initializing','creating','pending')`, [rid]);
      }).catch(() => {});
      ctx.log.error({ event: 'customer_checkout_setup_failed', order_id: placed.order_id, reason: String(error) });
      throw new AppError('INTERNAL', 'Checkout could not be initialized. Please retry.', 502);
    }
    const paymentRow = await ctx.db.query<{ id: string }>(
      'SELECT id FROM order_payments WHERE request_id=$1 AND status=\'pending\'', [rid],
    );
    return reply.code(201).send({
      ...placed,
      payment: { provider: 'razorpay', provider_order_id: providerOrder.order_id, amount_paise: placed.total_paise, currency_code: ctx.cfg.defaultCurrency, status: 'pending' },
      payment_url: paymentRow.rows[0] ? ctx.gateway.paymentUrl(paymentRow.rows[0].id) : null,
      mode: ctx.cfg.razorpayMode,
      delivery_otp_sent: b.fulfilment === 'delivery',
    });
  });

  app.get('/customer/orders', { preHandler: ctx.auth.requireRole('customer') }, async (req) => {
    const r = await ctx.db.query(
      `SELECT o.id,o.status,o.fulfilment,o.total_paise,o.currency_code,o.created_at,
              p.status AS payment_status,f.status AS fulfillment_status,d.status AS dispatch_status
         FROM orders o LEFT JOIN LATERAL (SELECT status FROM order_payments WHERE order_id=o.id ORDER BY created_at DESC LIMIT 1) p ON true
         LEFT JOIN order_fulfillment f ON f.order_id=o.id LEFT JOIN order_dispatches d ON d.order_id=o.id
        WHERE o.customer_user_id=$1 ORDER BY o.created_at DESC LIMIT 100`, [me(req).userId],
    );
    return { items: r.rows };
  });

  app.get('/customer/orders/:id', {
    preHandler: ctx.auth.requireRole('customer'),
    schema: { params: { type: 'object', required: ['id'], properties: { id: uuid } } },
  }, async (req) => {
    const id = (req.params as { id: string }).id;
    const r = await ctx.db.query(
      `SELECT o.id,o.status,o.fulfilment,o.delivery_address,o.total_paise,o.currency_code,o.created_at,
              p.provider_order_id,p.status AS payment_status,p.amount_paise,
              f.status AS fulfillment_status,d.id AS dispatch_id,d.status AS dispatch_status
         FROM orders o LEFT JOIN LATERAL (SELECT * FROM order_payments WHERE order_id=o.id ORDER BY created_at DESC LIMIT 1) p ON true
         LEFT JOIN order_fulfillment f ON f.order_id=o.id LEFT JOIN order_dispatches d ON d.order_id=o.id
        WHERE o.id=$1 AND o.customer_user_id=$2`,
      [id, me(req).userId],
    );
    if (!r.rows[0]) throw new AppError('NOT_FOUND', 'Order not found.');
    const items = await ctx.db.query(
      `SELECT p.name,p.sku,oi.price_paise,oi.status FROM order_items oi
         JOIN units u ON u.id=oi.unit_id JOIN batches b ON b.id=u.batch_id JOIN products p ON p.id=b.product_id
        WHERE oi.order_id=$1 ORDER BY p.name`, [id],
    );
    return { ...r.rows[0], items: items.rows };
  });

  app.post('/customer/orders/:id/payment/mock', {
    preHandler: ctx.auth.requireRole('customer'),
    schema: { params: { type: 'object', required: ['id'], properties: { id: uuid } },
      body: { type: 'object', required: ['outcome'], additionalProperties: false, properties: { outcome: { enum: ['success','failure'] } } } },
  }, async (req) => {
    if (ctx.cfg.razorpayMode !== 'mock' || !ctx.cfg.allowMockPayments) {
      throw new AppError('NOT_ALLOWED', 'Mock payments are disabled.');
    }
    const id = (req.params as { id: string }).id;
    const outcome = (req.body as { outcome: 'success'|'failure' }).outcome;
    const rid = requestId(req.headers);
    return ctx.db.tx(async (c) => {
      const payment = await c.query<{ id: string; order_id: string; provider_order_id: string; amount_paise: number; status: string }>(
        `SELECT p.id,p.order_id,p.provider_order_id,p.amount_paise,p.status
           FROM order_payments p JOIN orders o ON o.id=p.order_id
          WHERE p.order_id=$1 AND o.customer_user_id=$2 ORDER BY p.created_at DESC LIMIT 1 FOR UPDATE OF p`,
        [id, me(req).userId],
      );
      const p = payment.rows[0];
      if (!p) throw new AppError('NOT_FOUND', 'Pending payment not found.');
      if (p.status !== 'pending') {
        if ((outcome === 'success' && p.status === 'captured') || (outcome === 'failure' && p.status === 'failed')) {
          return { order_id: id, payment_status: p.status, idempotent: true };
        }
        throw new AppError('CONFLICT', 'Payment has already reached a different final state.', 409);
      }
      if (outcome === 'success') {
        await c.query(`UPDATE order_payments SET status='captured',provider_payment_id=$2,captured_at=now(),updated_at=now() WHERE id=$1`,
          [p.id, `mockpay_${rid.replace(/-/g,'')}`]);
        return { order_id: id, payment_status: 'captured', provider_order_id: p.provider_order_id };
      }
      await c.query(`UPDATE order_payments SET status='failed',failure_code='MOCK_PAYMENT_FAILED',updated_at=now() WHERE id=$1`, [p.id]);
      await c.query('SELECT cancel_order($1,$2)', [randomUUID(), id]);
      await c.query(`UPDATE order_fulfillment SET status='cancelled',updated_at=now() WHERE order_id=$1`, [id]);
      await addEvent(c, id, me(req).userId, 'awaiting_payment', 'cancelled', 'Mock payment failed');
      return { order_id: id, payment_status: 'failed', order_status: 'cancelled' };
    });
  });

  // Retailer accepts and prepares only captured orders belonging to its own shop.
  app.get('/retailer/customer-orders', { preHandler: ctx.auth.requireRole('retailer') }, async (req) => {
    const r = await ctx.db.query(
      `SELECT o.id,o.fulfilment,o.status,o.total_paise,o.currency_code,o.created_at,f.status AS fulfillment_status,
              count(oi.id)::int AS item_count
         FROM orders o JOIN order_fulfillment f ON f.order_id=o.id
         JOIN order_payments p ON p.order_id=o.id AND p.status='captured'
         LEFT JOIN order_items oi ON oi.order_id=o.id
        WHERE f.retailer_user_id=$1
        GROUP BY o.id,f.status ORDER BY o.created_at DESC LIMIT 100`, [me(req).userId],
    );
    return { items: r.rows };
  });

  app.patch('/retailer/customer-orders/:id/fulfillment', {
    preHandler: ctx.auth.requireRole('retailer'),
    schema: { params: { type: 'object', required: ['id'], properties: { id: uuid } },
      body: { type: 'object', required: ['status'], additionalProperties: false, properties: { status: { enum: ['accepted','preparing','ready'] } } } },
  }, async (req) => {
    const id = (req.params as { id: string }).id;
    const next = (req.body as { status: 'accepted'|'preparing'|'ready' }).status;
    return ctx.db.tx(async (c) => {
      const row = await c.query<{ status: string }>(
        `SELECT f.status FROM order_fulfillment f JOIN orders o ON o.id=f.order_id
          WHERE f.order_id=$1 AND f.retailer_user_id=$2 AND EXISTS(SELECT 1 FROM order_payments p WHERE p.order_id=o.id AND p.status='captured')
          FOR UPDATE OF f`, [id, me(req).userId],
      );
      const current = row.rows[0]?.status;
      const allowed: Record<string,string> = { awaiting_payment: 'accepted', accepted: 'preparing', preparing: 'ready' };
      if (!current) throw new AppError('NOT_FOUND', 'Paid order not found for this retailer.');
      if (allowed[current] !== next) throw new AppError('CONFLICT', 'Invalid fulfillment status transition.', 409);
      await c.query(`UPDATE order_fulfillment SET status=$2,updated_at=now() WHERE order_id=$1`, [id,next]);
      await addEvent(c,id,me(req).userId,current,next);
      return { order_id:id, fulfillment_status:next };
    });
  });

  app.post('/retailer/customer-orders/:id/dispatch', {
    preHandler: ctx.auth.requireRole('retailer'),
    schema: { params: { type: 'object', required: ['id'], properties: { id: uuid } } },
  }, async (req, reply) => {
    const id = (req.params as { id: string }).id;
    const row = await ctx.db.tx(async (c) => {
      const order = await c.query<{ retailer_id: string; status: string; fulfilment: string }>(
        `SELECT o.retailer_id,o.fulfilment,f.status FROM orders o JOIN order_fulfillment f ON f.order_id=o.id
          WHERE o.id=$1 AND f.retailer_user_id=$2
            AND EXISTS(SELECT 1 FROM order_payments p WHERE p.order_id=o.id AND p.status='captured')
          FOR UPDATE OF o,f`, [id, me(req).userId],
      );
      const o = order.rows[0];
      if (!o) throw new AppError('NOT_FOUND', 'Paid order not found.');
      if (o.fulfilment !== 'delivery' || o.status !== 'placed') {
        throw new AppError('CONFLICT', 'Only paid delivery orders can be dispatched.', 409);
      }
      if (order.rows[0].status !== 'ready') throw new AppError('CONFLICT', 'Order must be marked ready before dispatch.', 409);
      const dispatch = await c.query<{ id: string }>(
        `INSERT INTO order_dispatches(order_id,retailer_id,created_by)
         VALUES($1,$2,$3) RETURNING id`, [id,o.retailer_id,me(req).userId],
      );
      await c.query(`UPDATE order_fulfillment SET status='dispatched',updated_at=now() WHERE order_id=$1`, [id]);
      await addEvent(c,id,me(req).userId,'ready','dispatched');
      return dispatch.rows[0];
    });
    return reply.code(201).send({ order_id:id, dispatch_id:row.id, status:'created' });
  });

  app.get('/admin/order-dispatches', { preHandler: ctx.auth.requireRole('admin') }, async () => {
    const r = await ctx.db.query(
      `SELECT d.id AS dispatch_id,d.order_id,d.status AS dispatch_status,d.created_at,d.assigned_at,
              d.rider_user_id,ru.name AS rider_name,o.total_paise,o.currency_code,o.delivery_address,
              rt.id AS retailer_id,rt.shop_name
         FROM order_dispatches d JOIN orders o ON o.id=d.order_id
         JOIN retailers rt ON rt.id=d.retailer_id
         LEFT JOIN users ru ON ru.id=d.rider_user_id
        WHERE d.status IN ('created','assigned','picked_up')
        ORDER BY d.created_at DESC LIMIT 200`,
    );
    return { items:r.rows };
  });

  // Admin assigns a rider to a retailer-created order dispatch.
  app.post('/admin/order-dispatches/:id/assign', {
    preHandler: ctx.auth.requireRole('admin'),
    schema: { params: { type: 'object', required: ['id'], properties: { id: uuid } },
      body: { type: 'object', required: ['rider_user_id'], additionalProperties: false, properties: { rider_user_id: uuid } } },
  }, async (req) => {
    const id = (req.params as { id: string }).id;
    const riderId = (req.body as { rider_user_id: string }).rider_user_id;
    return ctx.db.tx(async (c) => {
      const d = await c.query<{ order_id: string; retailer_id: string; status: string }>(
        `SELECT order_id,retailer_id,status FROM order_dispatches WHERE id=$1 FOR UPDATE`, [id],
      );
      if (!d.rows[0] || d.rows[0].status !== 'created') throw new AppError('NOT_FOUND', 'Unassigned dispatch not found.');
      const rider = await c.query<{ hub_id: string | null }>(
        `SELECT rd.hub_id FROM riders rd JOIN users u ON u.id=rd.user_id
          WHERE rd.user_id=$1 AND rd.active=true AND u.status='active' FOR UPDATE OF rd`, [riderId],
      );
      if (!rider.rows[0]) throw new AppError('NOT_FOUND', 'Active rider not found.');
      const retailer = await c.query<{ hub_id: string | null }>('SELECT hub_id FROM retailers WHERE id=$1', [d.rows[0].retailer_id]);
      if (rider.rows[0].hub_id && retailer.rows[0]?.hub_id && rider.rows[0].hub_id !== retailer.rows[0].hub_id) {
        throw new AppError('NOT_ALLOWED', 'Rider and retailer belong to different hubs.');
      }
      await c.query(`UPDATE order_dispatches SET rider_user_id=$2,status='assigned',assigned_at=now(),updated_at=now() WHERE id=$1`, [id,riderId]);
      await addEvent(c,d.rows[0].order_id,me(req).userId,'dispatched','assigned', 'Rider assigned');
      return { dispatch_id:id, order_id:d.rows[0].order_id, rider_user_id:riderId, status:'assigned' };
    });
  });

  app.get('/rider/jobs', { preHandler: ctx.auth.requireRole('rider') }, async (req) => {
    await ensureActiveRider(ctx,me(req).userId);
    const r = await ctx.db.query(
      `SELECT d.id AS dispatch_id,d.status AS dispatch_status,d.created_at,d.assigned_at,d.picked_up_at,
              o.id AS order_id,o.total_paise,o.currency_code,o.delivery_address,o.status AS order_status,
              rt.shop_name,rt.address AS pickup_address
         FROM order_dispatches d JOIN orders o ON o.id=d.order_id
         JOIN retailers rt ON rt.id=d.retailer_id
        WHERE d.rider_user_id=$1 ORDER BY d.created_at DESC LIMIT 100`, [me(req).userId],
    );
    return { items:r.rows };
  });

  app.post('/rider/jobs/:id/pickup', {
    preHandler: ctx.auth.requireRole('rider'),
    schema: { params: { type: 'object', required: ['id'], properties: { id: uuid } } },
  }, async (req) => {
    const id = (req.params as { id: string }).id;
    await ensureActiveRider(ctx,me(req).userId);
    return ctx.db.tx(async (c) => {
      const r = await c.query<{ order_id: string; status: string }>(
        `SELECT order_id,status FROM order_dispatches WHERE id=$1 AND rider_user_id=$2 FOR UPDATE`, [id,me(req).userId],
      );
      if (!r.rows[0] || r.rows[0].status !== 'assigned') throw new AppError('NOT_FOUND', 'Assigned rider job not found.');
      await c.query(`UPDATE order_dispatches SET status='picked_up',picked_up_at=now(),updated_at=now() WHERE id=$1`, [id]);
      await c.query(`UPDATE order_fulfillment SET updated_at=now() WHERE order_id=$1`, [r.rows[0].order_id]);
      await addEvent(c,r.rows[0].order_id,me(req).userId,'dispatched','out_for_delivery');
      return { dispatch_id:id, order_id:r.rows[0].order_id, status:'picked_up' };
    });
  });

  app.post('/rider/jobs/:id/deliver', {
    preHandler: ctx.auth.requireRole('rider'),
    schema: { params: { type: 'object', required: ['id'], properties: { id: uuid } },
      body: { type: 'object', required: ['otp'], additionalProperties: false, properties: { otp: { type: 'string', pattern: '^[0-9]{6}$' } } } },
  }, async (req) => {
    const id = (req.params as { id: string }).id;
    const otp = (req.body as { otp: string }).otp;
    const rid = requestId(req.headers);
    await ensureActiveRider(ctx,me(req).userId);
    return ctx.db.tx(async (c) => {
      const r = await c.query<{ order_id: string; status: string; email: string | null }>(
        `SELECT d.order_id,d.status,u.email FROM order_dispatches d JOIN orders o ON o.id=d.order_id
          JOIN users u ON u.id=o.customer_user_id
         WHERE d.id=$1 AND d.rider_user_id=$2
            AND EXISTS(SELECT 1 FROM order_payments p WHERE p.order_id=o.id AND p.status='captured')
          FOR UPDATE OF d,o`, [id,me(req).userId],
      );
      if (!r.rows[0] || r.rows[0].status !== 'picked_up') throw new AppError('NOT_FOUND', 'Picked-up rider job not found.');
      if (!r.rows[0].email) throw new AppError('NOT_ALLOWED', 'Customer email is not available for delivery verification.');
      const hash = otpHash(ctx.cfg.otpSecret,r.rows[0].email,otp);
      await c.query('SELECT complete_order_sale($1,$2,$3,$4,$5)', [rid,r.rows[0].order_id,hash,null,new Date().toISOString()]);
      await c.query(`UPDATE order_dispatches SET status='delivered',delivered_at=now(),updated_at=now() WHERE id=$1`, [id]);
      await c.query(`UPDATE order_fulfillment SET status='delivered',updated_at=now() WHERE order_id=$1`, [r.rows[0].order_id]);
      await addEvent(c,r.rows[0].order_id,me(req).userId,'dispatched','delivered');
      return { dispatch_id:id, order_id:r.rows[0].order_id, status:'delivered' };
    });
  });
}
