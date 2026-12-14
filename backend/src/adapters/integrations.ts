/** Small provider boundary for optional HTTP integrations. Provider credentials stay in env/secret manager. */
export interface HttpProviderConfig { url:string; token:string; timeoutMs?:number }
export class HttpJsonProvider {
  constructor(private readonly config:HttpProviderConfig){const u=new URL(config.url);if(u.protocol!=='https:')throw new Error('Provider URL must use HTTPS');}
  async request<T>(path:string,body:unknown,idempotencyKey?:string):Promise<T>{
    const base=new URL(this.config.url);const target=new URL(path.replace(/^\//,''),base);
    if(target.origin!==base.origin)throw new Error('Provider path must remain on configured origin');
    const r=await fetch(target,{method:'POST',headers:{'content-type':'application/json',authorization:`Bearer ${this.config.token}`,...(idempotencyKey?{'idempotency-key':idempotencyKey}:{})},body:JSON.stringify(body),signal:AbortSignal.timeout(this.config.timeoutMs??10000),redirect:'error'});
    if(!r.ok)throw new Error(`Provider returned HTTP ${r.status}`);return await r.json() as T;
  }
}
export interface MessagingAdapter { send(to:string,template:string,variables:Record<string,string>,idempotencyKey:string):Promise<{messageId:string}> }
export interface MapsAdapter { geocode(address:string):Promise<{lat:number;lng:number}>; route(from:{lat:number;lng:number},to:{lat:number;lng:number}):Promise<{distanceMeters:number;durationSeconds:number}> }
export interface GstEInvoiceAdapter { createInvoice(payload:Record<string,unknown>,idempotencyKey:string):Promise<{irn:string;acknowledgement:string}> }
export interface LenderAdapter { submitApplication(payload:Record<string,unknown>,idempotencyKey:string):Promise<{lenderReference:string}>; fetchRepaymentStatus(reference:string):Promise<Record<string,unknown>> }
/** Storage contract; production object storage implementations must enforce private ACLs and short-lived signed URLs. */
export interface PrivateStorageAdapter { put(key:string,data:Uint8Array,contentType:string):Promise<void>; get(key:string):Promise<Uint8Array>; delete(key:string):Promise<void> }
