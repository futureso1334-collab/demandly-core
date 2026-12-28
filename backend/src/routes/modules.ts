import type { FastifyInstance } from 'fastify';
import { createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import type { Ctx } from '../context.js';
import { me } from '../auth.js';
import { otpHash } from '../crypto.js';
import { decodeCursor, encodeCursor, listQuery, requestId } from '../util.js';
import { AppError } from '../errors.js';
import { audit } from '../audit.js';
import { hashApiKey, isAllowedUpload, privateStoragePath, encryptSecret } from '../security-utils.js';
import { resolvePublicWebhookTarget } from '../webhook-ssrf.js';
const uuid={type:'string',format:'uuid'};
const csv=(v:unknown)=>{const raw=String(v??''),safe=/^\s*[=+@-]/.test(raw)?`'${raw}`:raw;return `"${safe.replace(/"/g,'""')}"`;};
export async function moduleRoutes(app:FastifyInstance,ctx:Ctx){
 // Brand API keys: high entropy, one-time display, SHA-256 at rest, scoped and revocable.
 app.post('/api-keys',{preHandler:ctx.auth.requireRole('brand'),schema:{body:{type:'object',additionalProperties:false,properties:{scopes:{type:'array',items:{enum:['read']},maxItems:1}}}}},async(req,rep)=>{const p=me(req),scopes:string[]=[...new Set<string>((req.body as any)?.scopes??['read'])];if(!scopes.length||scopes.some(s=>s!=='read'))throw new AppError('BAD_REQUEST','Invalid scopes.');const key=`dmd_${randomBytes(32).toString('base64url')}`;const r=await ctx.db.query(`INSERT INTO api_keys(brand_id,key_prefix,key_hash,scopes) VALUES($1,$2,$3,$4) RETURNING id,key_prefix,scopes,created_at`,[p.brandId,key.slice(0,12),hashApiKey(key),scopes]);return rep.code(201).send({...r.rows[0],api_key:key,warning:'Shown once only.'});});
 app.get('/api-keys',{preHandler:ctx.auth.requireRole('brand')},async req=>({items:(await ctx.db.query(`SELECT id,key_prefix,scopes,created_at,revoked_at FROM api_keys WHERE brand_id=$1 ORDER BY created_at DESC`,[me(req).brandId])).rows}));
 app.delete('/api-keys/:id',{preHandler:ctx.auth.requireRole('brand'),schema:{params:{type:'object',required:['id'],properties:{id:uuid}}}},async req=>{const r=await ctx.db.query(`UPDATE api_keys SET revoked_at=now() WHERE id=$1 AND brand_id=$2 AND revoked_at IS NULL RETURNING id`,[(req.params as any).id,me(req).brandId]);if(!r.rows[0])throw new AppError('NOT_FOUND','API key not found.');return{ok:true};});
 app.get('/partner-api/products',async req=>{const key=req.headers['x-api-key'];if(typeof key!=='string'||key.length>200)throw new AppError('UNAUTHORIZED','API key required.');const k=await ctx.db.query<any>(`SELECT brand_id,scopes FROM api_keys WHERE key_hash=$1 AND revoked_at IS NULL`,[hashApiKey(key)]);if(!k.rows[0]||!k.rows[0].scopes.includes('read'))throw new AppError('UNAUTHORIZED','Invalid API key.');return{items:(await ctx.db.query(`SELECT id,name,sku,mrp_paise FROM products WHERE brand_id=$1 ORDER BY name LIMIT 200`,[k.rows[0].brand_id])).rows};});
 // Exports are asynchronous, tenant-owned and expire after 24 hours.
 app.post('/exports',{preHandler:ctx.auth.requireRole('retailer','brand','admin'),schema:{body:{type:'object',required:['kind'],additionalProperties:false,properties:{kind:{enum:['tally','zoho','labels','report','erp']},params:{type:'object'}}}}},async(req,rep)=>{const r=await ctx.db.query(`INSERT INTO export_jobs(requested_by,kind,params) VALUES($1,$2,$3) RETURNING id,kind,status,created_at`,[me(req).userId,(req.body as any).kind,JSON.stringify((req.body as any).params??{})]);return rep.code(202).send(r.rows[0]);});
 app.get('/exports/:id',{preHandler:ctx.auth.requireRole('retailer','brand','admin'),schema:{params:{type:'object',required:['id'],properties:{id:uuid}}}},async req=>{const r=await ctx.db.query(`SELECT id,kind,status,error_code,expires_at,created_at,completed_at FROM export_jobs WHERE id=$1 AND requested_by=$2`,[(req.params as any).id,me(req).userId]);if(!r.rows[0])throw new AppError('NOT_FOUND','Export not found.');return r.rows[0];});
 app.get('/exports/:id/download',{preHandler:ctx.auth.requireRole('retailer','brand','admin'),schema:{params:{type:'object',required:['id'],properties:{id:uuid}}}},async(req,rep)=>{const r=await ctx.db.query<any>(`SELECT u.storage_key,u.content_type,u.expires_at FROM export_jobs e JOIN uploads u ON u.id=e.upload_id WHERE e.id=$1 AND e.requested_by=$2 AND e.status='done'`,[(req.params as any).id,me(req).userId]);const row=r.rows[0];if(!row||row.expires_at&&new Date(row.expires_at)<new Date())throw new AppError('NOT_FOUND','Export file unavailable.');const root=resolve(process.env.PRIVATE_STORAGE_DIR??'./private-storage'),path=privateStoragePath(root,row.storage_key);rep.header('content-type',row.content_type).header('content-disposition',`attachment; filename="export-${(req.params as any).id}.csv"`);return rep.send(await readFile(path));});
 // Private uploads: bounded base64 transfer, MIME sniffing, tenant ownership and non-public storage.
 app.post('/uploads',{preHandler:ctx.auth.requireRole('retailer','brand','admin','partner','rider'),schema:{body:{type:'object',required:['content_type','content_base64'],additionalProperties:false,properties:{content_type:{enum:['application/pdf','image/jpeg','image/png']},content_base64:{type:'string',maxLength:7000000}}}}},async(req,rep)=>{const p=me(req),b=req.body as any,data=Buffer.from(b.content_base64,'base64');if(!data.length||data.length>5*1024*1024)throw new AppError('BAD_REQUEST','Upload must be 1 byte to 5 MB.');const valid=b.content_type==='application/pdf'?data.subarray(0,5).toString()==='%PDF-':b.content_type==='image/png'?data.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10])):data.subarray(0,3).equals(Buffer.from([255,216,255]));if(!valid)throw new AppError('BAD_REQUEST','File signature does not match content_type.');const key=`uploads/${randomBytes(24).toString('hex')}`,root=resolve(process.env.PRIVATE_STORAGE_DIR??'./private-storage'),path=resolve(root,key);await mkdir(dirname(path),{recursive:true});await writeFile(path,data,{mode:0o600});const r=await ctx.db.query(`INSERT INTO uploads(owner_user_id,storage_key,content_type,is_private) VALUES($1,$2,$3,true) RETURNING id,content_type,created_at`,[p.userId,key,b.content_type]);return rep.code(201).send(r.rows[0]);});
 app.get('/uploads/:id',{preHandler:ctx.auth.requireRole('retailer','brand','admin','partner','rider'),schema:{params:{type:'object',required:['id'],properties:{id:uuid}}}},async(req,rep)=>{const r=await ctx.db.query<any>(`SELECT storage_key,content_type FROM uploads WHERE id=$1 AND owner_user_id=$2 AND is_private=true`,[(req.params as any).id,me(req).userId]);if(!r.rows[0])throw new AppError('NOT_FOUND','Upload not found.');const root=resolve(process.env.PRIVATE_STORAGE_DIR??'./private-storage'),path=resolve(root,r.rows[0].storage_key);if(!path.startsWith(root+'/'))throw new AppError('NOT_ALLOWED','Invalid storage key.');rep.header('content-type',r.rows[0].content_type).header('cache-control','private, no-store');return rep.send(await readFile(path));});
 app.post('/brand/documents',{preHandler:ctx.auth.requireRole('brand'),schema:{body:{type:'object',required:['doc_type','upload_id'],additionalProperties:false,properties:{doc_type:{type:'string',minLength:2,maxLength:60},upload_id:uuid,valid_until:{type:'string',format:'date'}}}}},async req=>{const p=me(req),b=req.body as any;const u=await ctx.db.query(`SELECT 1 FROM uploads WHERE id=$1 AND owner_user_id=$2 AND is_private=true`,[b.upload_id,p.userId]);if(!u.rows[0])throw new AppError('NOT_ALLOWED','Document upload must be private and owned by this user.');return(await ctx.db.query(`INSERT INTO brand_documents(brand_id,doc_type,upload_id,valid_until) VALUES($1,$2,$3,$4) RETURNING id,doc_type,status,valid_until,created_at`,[p.brandId,b.doc_type,b.upload_id,b.valid_until??null])).rows[0];});
 app.get('/brand/documents',{preHandler:ctx.auth.requireRole('brand')},async req=>({items:(await ctx.db.query(`SELECT id,doc_type,status,valid_until,created_at FROM brand_documents WHERE brand_id=$1 ORDER BY created_at DESC`,[me(req).brandId])).rows}));
 app.post('/products/:id/images',{preHandler:ctx.auth.requireRole('brand'),schema:{params:{type:'object',required:['id'],properties:{id:uuid}},body:{type:'object',required:['upload_id'],additionalProperties:false,properties:{upload_id:uuid,position:{type:'integer',minimum:0,maximum:20}}}}},async req=>{const p=me(req),b=req.body as any,id=(req.params as any).id;const u=await ctx.db.query(`SELECT 1 FROM uploads WHERE id=$1 AND owner_user_id=$2 AND is_private=true`,[b.upload_id,p.userId]);if(!u.rows[0])throw new AppError('NOT_ALLOWED','Upload is not owned by this user.');const own=await ctx.db.query(`SELECT 1 FROM products WHERE id=$1 AND brand_id=$2`,[id,p.brandId]);if(!own.rows[0])throw new AppError('NOT_FOUND','Product not found.');return(await ctx.db.query(`INSERT INTO product_images(product_id,upload_id,position) VALUES($1,$2,$3) RETURNING id,product_id,upload_id,position`,[id,b.upload_id,b.position??0])).rows[0];});
 // KYC queue exposes only masked metadata; reviewer decisions are auditable.
 app.get('/admin/kyc',{preHandler:ctx.auth.requireRole('admin')},async()=>({items:(await ctx.db.query(`SELECT k.id,k.retailer_id,k.doc_type,k.status,k.created_at,r.shop_name FROM retailer_kyc k JOIN retailers r ON r.id=k.retailer_id WHERE k.status='pending' ORDER BY k.created_at LIMIT 200`)).rows}));
 app.get('/retailer/kyc',{preHandler:ctx.auth.requireRole('retailer'),schema:{querystring:listQuery}},async req=>{
  const p=me(req),q=req.query as {cursor?:string;limit:number};
  const before=decodeCursor<{t:string;id:string}>(q.cursor);
  const [rows,profile]=await Promise.all([
    ctx.db.query(`SELECT id,doc_type,last4,upload_id,status,consent_at,created_at FROM retailer_kyc
      WHERE retailer_id=$1 AND ($2::timestamptz IS NULL OR (created_at,id)<($2,$3::uuid))
      ORDER BY created_at DESC,id DESC LIMIT $4`,[p.retailerId,before?.t??null,before?.id??null,q.limit+1]),
    ctx.db.query(`SELECT status FROM retailers WHERE id=$1`,[p.retailerId])
  ]);
  const items=rows.rows.slice(0,q.limit),latest=items[0] as any;
  return {status:latest?.status??'not_submitted',retailer_status:profile.rows[0]?.status??'pending',items,
    next_cursor:rows.rows.length>q.limit?encodeCursor({t:(items[items.length-1] as any).created_at,id:(items[items.length-1] as any).id}):null};
 });
 app.post('/retailer/kyc',{preHandler:ctx.auth.requireRole('retailer'),schema:{body:{type:'object',required:['doc_type','consent'],additionalProperties:false,properties:{doc_type:{enum:['aadhaar','pan','gstin','shop_license','bank']},last4:{type:'string',pattern:'^[0-9A-Z]{4}$'},upload_id:uuid,consent:{const:true}}}}},async req=>{const p=me(req),b=req.body as any;const r=await ctx.db.query(`INSERT INTO retailer_kyc(retailer_id,doc_type,last4,upload_id,consent_at) VALUES($1,$2,$3,$4,now()) RETURNING id,doc_type,status,created_at`,[p.retailerId,b.doc_type,b.last4??null,b.upload_id??null]);await ctx.db.query(`INSERT INTO kyc_review_events(actor_user_id,retailer_kyc_id,decision) VALUES($1,$2,'submitted')`,[p.userId,r.rows[0].id]);return r.rows[0];});
 app.patch('/admin/kyc/:id',{preHandler:ctx.auth.requireRole('admin'),schema:{params:{type:'object',required:['id'],properties:{id:uuid}},body:{type:'object',required:['decision'],additionalProperties:false,properties:{decision:{enum:['approved','rejected','needs_info']},note:{type:'string',maxLength:1000}}}}},async req=>{const p=me(req),id=(req.params as any).id,b=req.body as any;return ctx.db.tx(async c=>{const r=await c.query(`SELECT (review_retailer_kyc($1,$2,$3::approval_status,$4)).id AS id`,[p.userId,id,b.decision,b.note??null]);if(!r.rows[0])throw new AppError('NOT_FOUND','Pending KYC record not found.');await audit(c,p.userId,'kyc.review','retailer_kyc',id,{decision:b.decision});return (await c.query(`SELECT id,retailer_id,doc_type,status,created_at FROM retailer_kyc WHERE id=$1`,[id])).rows[0];});});
 app.patch('/products/:id',{preHandler:ctx.auth.requireRole('brand'),schema:{params:{type:'object',required:['id'],properties:{id:uuid}},body:{type:'object',minProperties:1,additionalProperties:false,properties:{name:{type:'string',minLength:1,maxLength:160},sku:{type:'string',maxLength:80},mrp_paise:{type:'integer',minimum:1},retailer_margin_bps:{type:'integer',minimum:0,maximum:10000},platform_fee_bps:{type:'integer',minimum:0,maximum:10000}}}}},async req=>{const p=me(req),id=(req.params as any).id,b=req.body as any,keys=Object.keys(b);if(Number(b.retailer_margin_bps??0)+Number(b.platform_fee_bps??0)>10000)throw new AppError('BAD_REQUEST','Combined margin and fee cannot exceed 10000 bps.');const sql=keys.map((k,i)=>`${k}=$${i+1}`).join(',');const r=await ctx.db.query(`UPDATE products SET ${sql} WHERE id=$${keys.length+1} AND brand_id=$${keys.length+2} RETURNING *`,[...keys.map(k=>b[k]),id,p.brandId]);if(!r.rows[0])throw new AppError('NOT_FOUND','Product not found.');return r.rows[0];});
 app.get('/retailer/capacity',{preHandler:ctx.auth.requireRole('retailer')},async req=>{
  const rid=me(req).retailerId!;
  const [caps,totals]=await Promise.all([
    ctx.db.query(`SELECT c.brand_id,b.name AS brand_name,c.max_units FROM retailer_capacity c JOIN brands b ON b.id=c.brand_id WHERE c.retailer_id=$1 ORDER BY b.name`,[rid]),
    ctx.db.query(`SELECT COALESCE(rl.max_units,cap.max_units,setting_int('stock.default_limit_units'))::int AS shelf_capacity_units,
      count(u.id) FILTER (WHERE u.status IN ('in_transit','at_retailer'))::int AS used_units
      FROM retailers r LEFT JOIN retailer_limits rl ON rl.retailer_id=r.id
      LEFT JOIN (SELECT retailer_id,sum(max_units)::int AS max_units FROM retailer_capacity WHERE retailer_id=$1 GROUP BY retailer_id) cap ON cap.retailer_id=r.id
      LEFT JOIN units u ON u.retailer_id=r.id WHERE r.id=$1 GROUP BY rl.max_units,cap.max_units`,[rid])
  ]);
  const summary=totals.rows[0]??{};
  return {items:caps.rows,shelf_capacity_units:summary.shelf_capacity_units??null,used_units:summary.used_units??0,available_units:summary.shelf_capacity_units==null?null:Math.max(0,summary.shelf_capacity_units-summary.used_units)};
 });
 app.get('/retailer/score',{preHandler:ctx.auth.requireRole('retailer')},async req=>{
  const rows=await ctx.db.query(`SELECT scan_accuracy,availability,conversion,payment,damage_returns,feedback,total,computed_at
    FROM retailer_scores WHERE retailer_id=$1 ORDER BY computed_at DESC LIMIT 20`,[me(req).retailerId]);
  const latest=rows.rows[0]??null;
  return {score:latest?.total??null,trust_score:latest?.total??null,...(latest??{}),items:rows.rows};
 });
 app.get('/retailer/history',{preHandler:ctx.auth.requireRole('retailer')},async req=>({items:(await ctx.db.query(`SELECT id,status,created_at FROM returns WHERE retailer_id=$1 ORDER BY created_at DESC LIMIT 100`,[me(req).retailerId])).rows}));
 app.get('/settlement-preferences',{preHandler:ctx.auth.requireRole('brand','retailer')},async req=>{const p=me(req),party=p.role==='brand'?'brand':'retailer',id=p.brandId??p.retailerId;return(await ctx.db.query(`SELECT cycle,weekday FROM settlement_preferences WHERE party=$1 AND party_id=$2`,[party,id])).rows[0]??{cycle:'weekly',weekday:null};});
 app.put('/settlement-preferences',{preHandler:ctx.auth.requireRole('brand','retailer'),schema:{body:{type:'object',required:['cycle'],additionalProperties:false,properties:{cycle:{enum:['daily','weekly']},weekday:{type:'integer',minimum:1,maximum:7}}}}},async req=>{const p=me(req),b=req.body as any,party=p.role==='brand'?'brand':'retailer',id=p.brandId??p.retailerId;if(b.cycle==='weekly'&&!b.weekday)throw new AppError('BAD_REQUEST','weekday required for weekly.');await ctx.db.query(`INSERT INTO settlement_preferences(party,party_id,cycle,weekday) VALUES($1,$2,$3,$4) ON CONFLICT(party,party_id) DO UPDATE SET cycle=excluded.cycle,weekday=excluded.weekday`,[party,id,b.cycle,b.weekday??null]);return{ok:true};});
 // Returns request: ownership is checked by server-derived retailer identity.
 app.post('/returns',{preHandler:ctx.auth.requireRole('retailer'),schema:{body:{type:'object',required:['reason','destination','qr_codes'],additionalProperties:false,properties:{reason:{enum:['damaged','expired','wrong_product','low_demand']},destination:{enum:['hub','brand','recycler']},hub_id:uuid,qr_codes:{type:'array',minItems:1,maxItems:200,uniqueItems:true,items:{type:'string'}}}}}},async req=>{const p=me(req),b=req.body as any,key=req.headers['idempotency-key'];if(typeof key!=='string'||!/^[0-9a-f-]{36}$/i.test(key))throw new AppError('BAD_REQUEST','Idempotency-Key UUID required.');if(b.destination==='hub'&&!b.hub_id)throw new AppError('BAD_REQUEST','hub_id required.');const r=await ctx.db.query<any>(`SELECT return_units($1,$2,$3,$4,$5,$6,$7) AS result`,[key,p.retailerId,[...b.qr_codes].sort(),b.reason,b.destination,b.hub_id??null,p.userId]);return r.rows[0].result;});

 // Webhook endpoints and delivery audit.
 app.post('/webhook-endpoints',{preHandler:ctx.auth.requireRole('brand'),schema:{body:{type:'object',required:['url','events'],additionalProperties:false,properties:{url:{type:'string',pattern:'^https://',maxLength:2048},events:{type:'array',minItems:1,maxItems:50,uniqueItems:true,items:{type:'string'}}}}}},async(req,rep)=>{const p=me(req),b=req.body as any,secret=randomBytes(32).toString('base64url');try{await resolvePublicWebhookTarget(b.url);}catch(e){throw new AppError('BAD_REQUEST',(e as Error).message||'Unsafe webhook URL.');}let encrypted:string;try{encrypted=encryptSecret(secret);}catch{throw new AppError('INTERNAL','Webhook secret encryption is not configured.',500);}const r=await ctx.db.query(`INSERT INTO webhook_endpoints(brand_id,url,secret_ref,signing_secret,events) VALUES($1,$2,'managed',$3,$4) RETURNING id,url,events,active`,[p.brandId,b.url,encrypted,b.events]);return rep.code(201).send({...r.rows[0],secret,warning:'Shown once.'});});
 app.get('/webhook-endpoints',{preHandler:ctx.auth.requireRole('brand')},async req=>({items:(await ctx.db.query(`SELECT id,url,events,active,created_at FROM webhook_endpoints WHERE brand_id=$1`,[me(req).brandId])).rows}));
 app.delete('/webhook-endpoints/:id',{preHandler:ctx.auth.requireRole('brand'),schema:{params:{type:'object',required:['id'],properties:{id:uuid}}}},async req=>{const r=await ctx.db.query(`UPDATE webhook_endpoints SET active=false WHERE id=$1 AND brand_id=$2 RETURNING id`,[(req.params as any).id,me(req).brandId]);if(!r.rows[0])throw new AppError('NOT_FOUND','Endpoint not found.');return{ok:true};});
 app.get('/webhook-endpoints/:id/deliveries',{preHandler:ctx.auth.requireRole('brand'),schema:{params:{type:'object',required:['id'],properties:{id:uuid}}}},async req=>{const id=(req.params as any).id,own=await ctx.db.query(`SELECT 1 FROM webhook_endpoints WHERE id=$1 AND brand_id=$2`,[id,me(req).brandId]);if(!own.rows[0])throw new AppError('NOT_FOUND','Endpoint not found.');return{items:(await ctx.db.query(`SELECT event_key,status,response_code,detail,created_at FROM webhook_delivery_log WHERE endpoint_id=$1 ORDER BY created_at DESC LIMIT 100`,[id])).rows};});
 // Signed lender callbacks are durably inboxed and idempotent; credentials are lender-specific.
 app.post('/lenders/:lender/callback',{schema:{params:{type:'object',required:['lender'],properties:{lender:{type:'string',pattern:'^[a-z0-9_-]{2,40}$'}}},body:{type:'object'}}},async(req,rep)=>{const lender=(req.params as any).lender,body=req.body as any,event=String(body?.event_id??''),secret=process.env[`LENDER_${lender.toUpperCase()}_WEBHOOK_SECRET`],raw=req.rawBody??Buffer.from(JSON.stringify(body??{})),sig=req.headers['x-lender-signature'];if(!secret||!event||typeof sig!=='string')throw new AppError('UNAUTHORIZED','Lender callback not configured.');const expected=createHmac('sha256',secret).update(raw).digest('hex');if(sig.length!==expected.length||!timingSafeEqual(Buffer.from(sig),Buffer.from(expected)))throw new AppError('INVALID_SIGNATURE','Invalid lender signature.');const r=await ctx.db.query(`INSERT INTO lender_callback_inbox(lender_code,event_id,payload) VALUES($1,$2,$3) ON CONFLICT DO NOTHING RETURNING event_id`,[lender,event,JSON.stringify(body)]);return rep.code(r.rows.length?202:200).send({accepted:true,duplicate:!r.rows.length});});
 app.get('/finance/applications',{preHandler:ctx.auth.requireRole('admin','retailer')},async req=>{const p=me(req),q=p.role==='admin'?await ctx.db.query(`SELECT fa.id,fa.status,fa.lender_ref,fa.created_at,fo.retailer_id,fo.amount_paise FROM finance_applications fa JOIN finance_offers fo ON fo.id=fa.offer_id ORDER BY fa.created_at DESC LIMIT 200`):await ctx.db.query(`SELECT fa.id,fa.status,fa.lender_ref,fa.created_at,fo.retailer_id,fo.amount_paise FROM finance_applications fa JOIN finance_offers fo ON fo.id=fa.offer_id WHERE fo.retailer_id=$1 ORDER BY fa.created_at DESC LIMIT 100`,[p.retailerId]);return{items:q.rows};});
 app.get('/finance/applications/:id/repayments',{preHandler:ctx.auth.requireRole('admin','retailer'),schema:{params:{type:'object',required:['id'],properties:{id:uuid}}}},async req=>{const p=me(req),q=await ctx.db.query(`SELECT fr.id,fr.application_id,fr.amount_paise,fr.lender_ref,fr.created_at FROM finance_repayments fr JOIN finance_applications fa ON fa.id=fr.application_id JOIN finance_offers fo ON fo.id=fa.offer_id WHERE fr.application_id=$1 AND ($2::boolean OR fo.retailer_id=$3) ORDER BY fr.created_at DESC`,[(req.params as any).id,p.role==='admin',p.retailerId??null]);return{items:q.rows};});
 app.get('/partner/retailers',{preHandler:ctx.auth.requireRole('partner')},async req=>({
   items:(await ctx.db.query(
     `SELECT r.id,r.shop_name,r.category,r.city,r.pincode,pr.onboarded,r.status
        FROM partner_retailers pr JOIN retailers r ON r.id=pr.retailer_id
       WHERE pr.partner_user_id=$1 ORDER BY r.shop_name LIMIT 200`,
     [me(req).userId],
   )).rows
 }));
 app.get('/partner/commissions',{preHandler:ctx.auth.requireRole('partner')},async req=>({items:(await ctx.db.query(`SELECT id,source_type,source_id,amount_paise,currency_code,created_at FROM partner_commissions WHERE partner_user_id=$1 ORDER BY created_at DESC LIMIT 200`,[me(req).userId])).rows}));
 app.post('/partner/payouts',{preHandler:ctx.auth.requireRole('partner'),schema:{body:{type:'object',required:['amount_paise'],additionalProperties:false,properties:{amount_paise:{type:'integer',minimum:100}}}}},async(req,rep)=>{const p=me(req),amount=(req.body as any).amount_paise,r=await ctx.db.tx(async c=>{await c.query(`SELECT pg_advisory_xact_lock(hashtextextended($1,0))`,[p.userId]);const a=await c.query<any>(`SELECT coalesce(sum(amount_paise),0)::bigint n FROM partner_commissions WHERE partner_user_id=$1`,[p.userId]);const b=await c.query<any>(`SELECT coalesce(sum(amount_paise),0)::bigint n FROM partner_payouts WHERE partner_user_id=$1 AND status IN ('requested','processing','paid')`,[p.userId]);if(amount>Number(a.rows[0].n)-Number(b.rows[0].n))throw new AppError('BAD_AMOUNT','Payout exceeds available balance.');return c.query(`INSERT INTO partner_payouts(partner_user_id,amount_paise) VALUES($1,$2) RETURNING id,amount_paise,status,requested_at`,[p.userId,amount]);});return rep.code(202).send(r.rows[0]);});
 app.get('/partner/payouts',{preHandler:ctx.auth.requireRole('partner')},async req=>({items:(await ctx.db.query(`SELECT id,amount_paise,status,provider_ref,requested_at,completed_at,failure_reason FROM partner_payouts WHERE partner_user_id=$1 ORDER BY requested_at DESC LIMIT 100`,[me(req).userId])).rows}));
 app.get('/reports/brand/daily',{preHandler:ctx.auth.requireRole('brand')},async req=>({items:(await ctx.db.query(`SELECT day,currency_code,units_sold,gross_paise,brand_paise FROM brand_report WHERE brand_id=$1 ORDER BY day DESC LIMIT 365`,[me(req).brandId])).rows}));
 app.get('/reports/retailer/daily',{preHandler:ctx.auth.requireRole('retailer')},async req=>({items:(await ctx.db.query(`SELECT day,currency_code,units_sold,gross_paise,margin_paise FROM retailer_report WHERE retailer_id=$1 ORDER BY day DESC LIMIT 365`,[me(req).retailerId])).rows}));
 app.get('/admin/audit-log',{preHandler:ctx.auth.requireRole('admin')},async req=>{const n=Math.min(200,Math.max(1,Number((req.query as any).limit??100)||100));return{items:(await ctx.db.query(`SELECT id,actor_user_id,action,entity,entity_id,detail,created_at FROM audit_log ORDER BY id DESC LIMIT $1`,[n])).rows};});

 
// Retailer order queue and OTP-verified fulfilment. Tenant ownership is always
 // derived from the access token; the OTP is HMACed exactly as on order creation.
 app.get('/orders',{preHandler:ctx.auth.requireRole('retailer'),schema:{querystring:listQuery}},async req=>{
  const p=me(req),q=req.query as {cursor?:string;limit:number},cur=decodeCursor<{t:string;id:string}>(q.cursor);
  const rows=await ctx.db.query(`SELECT o.id,o.fulfilment,o.status,o.total_paise,o.currency_code,o.created_at,
    count(i.id)::int AS item_count,
    COALESCE(jsonb_agg(jsonb_build_object('product_name',pr.name,'quantity',1,'price_paise',i.price_paise,'status',i.status))
      FILTER (WHERE i.id IS NOT NULL),'[]'::jsonb) AS items
    FROM orders o LEFT JOIN order_items i ON i.order_id=o.id
    LEFT JOIN units u ON u.id=i.unit_id LEFT JOIN batches b ON b.id=u.batch_id
    LEFT JOIN products pr ON pr.id=b.product_id
    WHERE o.retailer_id=$1 AND EXISTS(SELECT 1 FROM order_payments p WHERE p.order_id=o.id AND p.status='captured')
       AND ($2::timestamptz IS NULL OR (o.created_at,o.id)<($2,$3::uuid))
    GROUP BY o.id ORDER BY o.created_at DESC,o.id DESC LIMIT $4`,
    [p.retailerId,cur?.t??null,cur?.id??null,q.limit+1]);
  const items=rows.rows.slice(0,q.limit),last=items[items.length-1] as any;
  return {items,next_cursor:rows.rows.length>q.limit?encodeCursor({t:last.created_at,id:last.id}):null};
 });
 app.post('/orders/fulfil',{preHandler:ctx.auth.requireRole('retailer'),schema:{body:{type:'object',required:['order_id','otp'],additionalProperties:false,properties:{order_id:uuid,otp:{type:'string',pattern:'^[0-9]{6}$'}}}}},async req=>{
  const p=me(req),b=req.body as {order_id:string;otp:string},rid=requestId(req.headers);
  return ctx.db.tx(async c=>{
    const own=await c.query<{phone:string}>(`SELECT u.phone FROM orders o JOIN users u ON u.id=o.customer_user_id
      WHERE o.id=$1 AND o.retailer_id=$2 AND o.status NOT IN ('completed','cancelled')
         AND EXISTS(SELECT 1 FROM order_payments p WHERE p.order_id=o.id AND p.status='captured')`,[b.order_id,p.retailerId]);
    if(!own.rows[0])throw new AppError('NOT_FOUND','Order not found or no longer available.');
    const hash=otpHash(ctx.cfg.otpSecret,own.rows[0].phone,b.otp);
    const result=await c.query(`SELECT complete_order_sale($1,$2,$3,$4,$5) AS result`,[rid,b.order_id,hash,null,new Date().toISOString()]);
    return result.rows[0].result;
  });
 });
 // Retailer support tickets are persisted and scoped to the authenticated shop.
 app.get('/support/tickets',{preHandler:ctx.auth.requireRole('retailer'),schema:{querystring:listQuery}},async req=>{
  const p=me(req),q=req.query as {cursor?:string;limit:number},cur=decodeCursor<{t:string;id:string}>(q.cursor);
  const rows=await ctx.db.query(`SELECT id,subject,description AS message,status,created_at,updated_at FROM retailer_support_tickets
    WHERE retailer_id=$1 AND ($2::timestamptz IS NULL OR (created_at,id)<($2,$3::uuid))
    ORDER BY created_at DESC,id DESC LIMIT $4`,[p.retailerId,cur?.t??null,cur?.id??null,q.limit+1]);
  const items=rows.rows.slice(0,q.limit),last=items[items.length-1] as any;
  return {items,next_cursor:rows.rows.length>q.limit?encodeCursor({t:last.created_at,id:last.id}):null};
 });
 app.post('/support/tickets',{preHandler:ctx.auth.requireRole('retailer'),schema:{body:{type:'object',required:['subject','message'],additionalProperties:false,properties:{subject:{type:'string',minLength:3,maxLength:160},message:{type:'string',minLength:1,maxLength:5000}}}}},async(req,rep)=>{
  const p=me(req),b=req.body as {subject:string;message:string};
  const row=await ctx.db.query(`INSERT INTO retailer_support_tickets(retailer_id,created_by,subject,description)
    VALUES($1,$2,$3,$4) RETURNING id,subject,description AS message,status,created_at,updated_at`,[p.retailerId,p.userId,b.subject.trim(),b.message.trim()]);
  return rep.code(201).send(row.rows[0]);
 });
 // Activity notifications are derived from persisted retailer events (never demo data).
 app.get('/notifications',{preHandler:ctx.auth.requireRole('retailer'),schema:{querystring:listQuery}},async req=>{
  const p=me(req),q=req.query as {cursor?:string;limit:number},cur=decodeCursor<{t:string;id:string}>(q.cursor);
  const rows=await ctx.db.query(`SELECT * FROM (
    SELECT m.id::text AS id,m.created_at,'stock_'||m.status::text AS kind,'Stock update'::text AS title,m.status::text AS detail
      FROM stock_movements m WHERE m.retailer_id=$1
    UNION ALL
    SELECT s.id::text,s.sold_at,'sale_recorded','Sale recorded',s.price_paise::text FROM sales s WHERE s.retailer_id=$1
    UNION ALL
    SELECT st.id::text,st.created_at,'settlement_'||st.status::text,'Settlement update',st.amount_paise::text
      FROM settlements st WHERE st.party='retailer' AND st.party_id=$1
    UNION ALL
    SELECT d.id::text,d.created_at,'dispute_'||d.status::text,'Dispute update',d.reason FROM disputes d WHERE d.retailer_id=$1
    UNION ALL
    SELECT o.id::text,o.created_at,'order_'||o.status::text,'Order update',o.fulfilment FROM orders o WHERE o.retailer_id=$1
    UNION ALL
    SELECT k.id::text,k.created_at,'kyc_'||k.status::text,'KYC update',k.doc_type FROM retailer_kyc k WHERE k.retailer_id=$1
  ) events WHERE ($2::timestamptz IS NULL OR (created_at,id)<($2,$3))
  ORDER BY created_at DESC,id DESC LIMIT $4`,[p.retailerId,cur?.t??null,cur?.id??null,q.limit+1]);
  const items=rows.rows.slice(0,q.limit),last=items[items.length-1] as any;
  return {items,next_cursor:rows.rows.length>q.limit?encodeCursor({t:last.created_at,id:last.id}):null};
 });
 // Active lender offers explicitly assigned to this retailer or offered to all retailers.
 app.get('/finance/offers',{preHandler:ctx.auth.requireRole('retailer'),schema:{querystring:listQuery}},async req=>{
  const p=me(req),q=req.query as {cursor?:string;limit:number},cur=decodeCursor<{t:string;id:string}>(q.cursor);
  const rows=await ctx.db.query(`SELECT f.id,f.kind,f.amount_paise,f.currency_code,f.annual_rate_bps,f.tenure_days,f.expires_at,
    l.name AS lender_name FROM finance_offers f JOIN lender_partners l ON l.id=f.lender_id
    WHERE l.active=true AND (f.retailer_id=$1 OR f.retailer_id IS NULL) AND f.brand_id IS NULL AND f.expires_at>now()
      AND ($2::timestamptz IS NULL OR (f.expires_at,f.id)<($2,$3::uuid))
    ORDER BY f.expires_at,f.id LIMIT $4`,[p.retailerId,cur?.t??null,cur?.id??null,q.limit+1]);
  const items=rows.rows.slice(0,q.limit),last=items[items.length-1] as any;
  return {items,next_cursor:rows.rows.length>q.limit?encodeCursor({t:last.expires_at,id:last.id}):null};
 });

}
export async function processExportJobs(ctx:Ctx,limit=5){let n=0;for(let i=0;i<limit;i++){const job=await ctx.db.tx(async c=>{const r=await c.query<any>(`SELECT id,requested_by,kind FROM export_jobs WHERE status='queued' ORDER BY created_at LIMIT 1 FOR UPDATE SKIP LOCKED`);if(!r.rows[0])return null;await c.query(`UPDATE export_jobs SET status='processing',started_at=now() WHERE id=$1`,[r.rows[0].id]);return r.rows[0];});if(!job)break;try{let rows:any[]=[];if(job.kind==='report'){const u=await ctx.db.query<any>(`SELECT role FROM users WHERE id=$1`,[job.requested_by]);if(u.rows[0]?.role==='brand')rows=(await ctx.db.query(`SELECT day,currency_code,units_sold,gross_paise,brand_paise FROM brand_report WHERE brand_id=(SELECT id FROM brands WHERE user_id=$1) ORDER BY day DESC LIMIT 10000`,[job.requested_by])).rows;else if(u.rows[0]?.role==='retailer')rows=(await ctx.db.query(`SELECT day,currency_code,units_sold,gross_paise,margin_paise FROM retailer_report WHERE retailer_id=(SELECT id FROM retailers WHERE user_id=$1) ORDER BY day DESC LIMIT 10000`,[job.requested_by])).rows;else rows=(await ctx.db.query(`SELECT id,action,entity,entity_id,created_at FROM audit_log ORDER BY id DESC LIMIT 10000`)).rows;}else if(job.kind==='labels')rows=(await ctx.db.query(`SELECT p.name,b.batch_no,u.qr_code FROM units u JOIN batches b ON b.id=u.batch_id JOIN products p ON p.id=b.product_id WHERE p.brand_id=(SELECT id FROM brands WHERE user_id=$1) ORDER BY p.name LIMIT 10000`,[job.requested_by])).rows;else throw new Error('ERP export connector is not configured');const keys=[...new Set(rows.flatMap(r=>Object.keys(r)))],text=[keys.map(csv).join(','),...rows.map(r=>keys.map(k=>csv(r[k])).join(','))].join('\n'),root=resolve(process.env.PRIVATE_STORAGE_DIR??'./private-storage'),key=`exports/${job.id}.csv`,path=resolve(root,key);await mkdir(dirname(path),{recursive:true});await writeFile(path,text,{mode:0o600});const up=await ctx.db.query<any>(`INSERT INTO uploads(owner_user_id,storage_key,content_type,is_private,expires_at) VALUES($1,$2,'text/csv',true,now()+interval '24 hours') RETURNING id`,[job.requested_by,key]);await ctx.db.query(`UPDATE export_jobs SET status='done',upload_id=$2,expires_at=now()+interval '24 hours',completed_at=now() WHERE id=$1`,[job.id,up.rows[0].id]);n++;}catch(e){ctx.log.error(e);await ctx.db.query(`UPDATE export_jobs SET status='failed',error_code='EXPORT_FAILED',completed_at=now() WHERE id=$1`,[job.id]);}}return n;}
