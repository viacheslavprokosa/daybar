import type { PlannerAPI } from '../shared/model';
const api=(window as unknown as {daybar:PlannerAPI}).daybar;
const container=document.getElementById('reminder-cards')!;
const message=document.getElementById('reminder-message')!;
const make=<K extends keyof HTMLElementTagNameMap>(tag:K, cls:string, text?:string)=>{
  const element=document.createElement(tag);element.className=cls;if(text!==undefined)element.textContent=text;return element;
};
let serial=0;
async function render():Promise<void>{
  const request=++serial;
  try{
    const events=await api.listOutstanding();
    if(request!==serial)return;
    container.replaceChildren();
    if(!events.length){container.append(make('div','empty-state','Усі події підтверджено.'));return;}
    for(const event of events){
      const card=make('article','reminder-list-card'),content=make('div','card-text');
      const date=new Intl.DateTimeFormat('uk-UA',{day:'numeric',month:'short',hour:'2-digit',minute:'2-digit'}).format(new Date(event.startAt));
      content.append(make('h3','',event.title),make('p','',date));
      if(event.notes||event.description)content.append(make('p','',event.notes||event.description));
      const ack=make('button','primary','✓ Побачив');
      ack.onclick=async()=>{ack.disabled=true;try{await api.acknowledge(event.id);await render();}catch(error){message.textContent=String(error);ack.disabled=false;}};
      card.append(content,ack);container.append(card);
    }
  }catch(error){message.textContent=String(error);}
}
document.getElementById('open-daybar')!.onclick=()=>void api.openPlanner();
api.onChanged(()=>void render());void render();
