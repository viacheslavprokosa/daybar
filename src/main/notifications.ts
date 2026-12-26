import { Notification, shell } from 'electron';
import type { PlannerEvent } from '../shared/model';

export class NotificationManager {
  private readonly notifications=new Map<string,Notification>();
  constructor(private readonly acknowledge:(id:string)=>void,private readonly showReminder:()=>void,
    private readonly showPopup:()=>boolean){}
  show(event: PlannerEvent): void {
    this.clear(event.id);
    if(!Notification.isSupported()){
      shell.beep();this.showReminder();return;
    }
    const notification=new Notification({
      title:event.title,subtitle:'Daybar • час події',
      body:event.notes || event.description || 'Підтвердьте, що побачили нагадування.',
      silent:false,sound:'Glass',actions:[{type:'button',text:'Побачив'}],closeButtonText:'Закрити'
    });
    this.notifications.set(event.id,notification);
    notification.on('action',()=>this.acknowledge(event.id));
    notification.on('click',()=>this.showReminder());
    notification.on('failed',()=>{
      // Unsigned apps or blocked native notifications should still provide a visible acknowledgement path.
      shell.beep();this.showReminder();
    });
    notification.on('close',()=>{if(this.notifications.get(event.id)===notification)this.notifications.delete(event.id);});
    notification.show();
    if(this.showPopup())this.showReminder();
  }
  reconcile(activeIds: ReadonlySet<string>):void {for(const id of this.notifications.keys())if(!activeIds.has(id))this.clear(id);}
  clear(id:string):void {const n=this.notifications.get(id);this.notifications.delete(id);n?.close();}
  clearAll():void {for(const id of this.notifications.keys())this.clear(id);}
}
