import { createHmac } from 'node:crypto';
import type { Storage } from './storage';
import type { SecretStore } from './secrets';

export function signWebhook(secret: string,timestamp: string,payload: string): string {
  return 'sha256='+createHmac('sha256',secret).update(timestamp+'.'+payload,'utf8').digest('hex');
}
export function retryDelayMs(attempts: number): number {
  return Math.min(24*60*60_000,30_000*2**Math.max(0,attempts-1));
}
const MAX_ATTEMPTS=8;

export class WebhookService {
  private timer: ReturnType<typeof setInterval> | null = null;
  private running=false;
  private stopped=true;
  private revision=0;
  invalidate():void {this.revision++;}
  constructor(private readonly storage: Storage,private readonly secrets: SecretStore,private readonly request=fetch) {}
  start(): void {if(this.timer)return;this.stopped=false;this.timer=setInterval(()=>void this.flush(),15_000);void this.flush();}
  stop(): void {this.stopped=true;if(this.timer)clearInterval(this.timer);this.timer=null;}
  async flush(): Promise<void> {
    if(this.running||this.stopped)return;
    this.running=true;
    try {
      const revision=this.revision;
      const secret=this.secrets.get('webhook');
      const configuredUrl=this.storage.setting('webhookUrl');
      if(!secret||!configuredUrl)return;
      for(const delivery of this.storage.pendingDeliveries(new Date().toISOString())){
        if(this.stopped || revision!==this.revision || this.storage.setting('webhookUrl')!==configuredUrl)break;
        if(delivery.url!==configuredUrl){this.storage.failed(delivery.id,delivery.attempts,new Date().toISOString(),'Destination changed',true);continue;}
        const timestamp=Math.floor(Date.now()/1000).toString();
        try {
          const response=await this.request(delivery.url,{
            method:'POST',redirect:'error',signal:AbortSignal.timeout(10_000),body:delivery.payload,
            headers:{'Content-Type':'application/json','X-Daybar-Delivery':delivery.id,'X-Daybar-Timestamp':timestamp,
              'X-Daybar-Signature':signWebhook(secret,timestamp,delivery.payload)}
          });
          if(!response.ok) throw new Error(`HTTP ${response.status}`);
          if(this.stopped||revision!==this.revision)return;
          this.storage.delivered(delivery.id,new Date().toISOString());
        } catch(error) {
          if(this.stopped||revision!==this.revision)return;
          const attempts=delivery.attempts+1;
          this.storage.failed(delivery.id,attempts,new Date(Date.now()+retryDelayMs(attempts)).toISOString(),
            error instanceof Error ? error.message : 'Webhook delivery failed',attempts>=MAX_ATTEMPTS);
        }
      }
    } catch(error) { console.error('Webhook worker:',error instanceof Error?error.message:'Unknown error'); }
    finally {this.running=false;}
  }
}
