import { Storage } from './storage';
import type { PlannerEvent } from '../shared/model';

export const CHECK_INTERVAL_MS=60_000;
const CATCHUP_MS=24*60*60_000;

export class Scheduler {
  private timer: ReturnType<typeof setInterval> | null = null;
  constructor(private readonly storage: Storage, private readonly repeatMinutes: ()=>number,
    private readonly notify: (event: PlannerEvent)=>void, private readonly onChanged: ()=>void,
    private readonly onError: (error: unknown)=>void = console.error) {}
  start(): void {
    if(this.timer) return;
    this.tick();
    this.timer=setInterval(()=>this.tick(),CHECK_INTERVAL_MS);
  }
  stop(): void {if(this.timer)clearInterval(this.timer);this.timer=null;}
  tick(now=new Date()): void {
    try {
      const iso=now.toISOString();
      const catchup=new Date(now.getTime()-CATCHUP_MS).toISOString();
      const repeatBefore=new Date(now.getTime()-this.repeatMinutes()*60_000).toISOString();
      const due=this.storage.due(iso,catchup,repeatBefore);
      for(const candidate of due){
        const event=this.storage.markAlert(candidate.id,iso);
        if(event) this.notify(event);
      }
      if(due.length) this.onChanged();
    } catch(error) { this.onError(error); }
  }
}
