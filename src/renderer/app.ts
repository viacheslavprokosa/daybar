import type { DayView, EventInput, PlannerAPI, PlannerEvent, Settings, SettingsPatch } from '../shared/model';
import { dayRange, localDay, shiftDay } from '../shared/dates';

const api=(window as unknown as {daybar:PlannerAPI}).daybar;
const el=<T extends HTMLElement=HTMLElement>(id:string):T=>{
  const node=document.getElementById(id);if(!node)throw new Error('Missing element '+id);return node as T;
};
const input=(id:string)=>el<HTMLInputElement>(id);
const textArea=(id:string)=>el<HTMLTextAreaElement>(id);
const button=(id:string)=>el<HTMLButtonElement>(id);
const make=<K extends keyof HTMLElementTagNameMap>(tag:K,cls='',text?:string):HTMLElementTagNameMap[K]=>{
  const e=document.createElement(tag);if(cls)e.className=cls;if(text!==undefined)e.textContent=text;return e;
};
const timeFormat=new Intl.DateTimeFormat('uk-UA',{hour:'2-digit',minute:'2-digit'});
const fullDay=new Intl.DateTimeFormat('uk-UA',{weekday:'long',day:'numeric',month:'long',year:'numeric'});
const shortTime=(iso:string)=>timeFormat.format(new Date(iso));
const dateTime=(iso:string)=>new Intl.DateTimeFormat('uk-UA',{day:'numeric',month:'short',hour:'2-digit',minute:'2-digit'}).format(new Date(iso));
const statuses={pending:'Заплановано',fired:'Очікує підтвердження',acknowledged:'Побачив'} as const;
let day=localDay(),selected:string|null=null,view:'calendar'|'settings'|'reminders'='calendar',data:DayView|null=null;
let editingId:string|undefined,requestSerial=0,toastTimer:number|undefined,settingsBusy=false,draftNotes:string|null=null;
let lastSelected:string|null=null,scrollToNow=true,lastDay='';

function showToast(message:string,error=false):void{
  const toast=el('toast');toast.textContent=message;toast.classList.toggle('error',error);toast.classList.remove('hidden');
  if(toastTimer)window.clearTimeout(toastTimer);
  toastTimer=window.setTimeout(()=>toast.classList.add('hidden'),4200);
}
function report(error:unknown):void{showToast(error instanceof Error?error.message:String(error),true);}
async function run<T>(fn:()=>Promise<T>,buttonEl?:HTMLButtonElement):Promise<T|undefined>{
  if(buttonEl)buttonEl.disabled=true;
  try{return await fn();}catch(error){report(error);return undefined;}finally{if(buttonEl)buttonEl.disabled=false;}
}
function setView(next:typeof view):void {
  view=next;
  for(const name of ['calendar','reminders','settings'] as const){
    el(name+'-view').classList.toggle('hidden',name!==view);
    el('nav-'+name).classList.toggle('selected',name===view);
  }
  if(next==='settings' && data)fillSettings(data.settings);
  if(next==='reminders')renderReminders();
}
function selectEvent(id:string|null):void {
  if(selected===id)return;
  if(selected!==id && draftNotes!==null && !window.confirm('Відкинути незбережені примітки?'))return;
  selected=id;draftNotes=null;renderCalendar();
}
function goDay(next:string,selectId:string|null=null):void {
  if(draftNotes!==null && !window.confirm('Відкинути незбережені примітки?'))return;
  day=next;selected=selectId;draftNotes=null;scrollToNow=true;setView('calendar');void reload();
}

async function reload():Promise<void>{
  const ticket=++requestSerial;
  try{
    const next=await api.getDay(day);
    if(ticket!==requestSerial)return;
    data=next;
    if(selected && !data.events.some(event=>event.id===selected)){selected=null;draftNotes=null;}
    renderSidebar();
    if(view==='calendar')renderCalendar();
    if(view==='reminders')renderReminders();
    if(view==='settings')renderSettingsStatus(data.settings);
  }catch(error){report(error);}
}
function renderSidebar():void {
  if(!data)return;
  el('reminder-count').textContent=String(data.outstanding.length);
  el('connection-dot').classList.toggle('on',data.settings.googleConnected);
  el('connection-text').textContent=data.settings.googleConnected?'Google Calendar':'Локальний календар';
  el('last-sync').textContent=data.syncError?data.syncError:(data.settings.lastSyncAt?'Оновлено: '+dateTime(data.settings.lastSyncAt):'Події зберігаються на Mac.');
  button('quick-sync').disabled=!data.settings.googleConnected;
}
function renderWeek():void {
  const box=el('week-strip');box.replaceChildren();
  const date=new Date(dayRange(day).start);
  const weekday=(date.getDay()+6)%7;
  const monday=shiftDay(day,-weekday);
  const format=new Intl.DateTimeFormat('uk-UA',{weekday:'short'});
  for(let i=0;i<7;i++){
    const dateString=shiftDay(monday,i),parsed=new Date(dayRange(dateString).start);
    const b=make('button','week-day');
    b.classList.toggle('active',dateString===day);b.classList.toggle('is-today',dateString===localDay());
    b.setAttribute('aria-label',fullDay.format(parsed));
    b.setAttribute('aria-pressed',String(dateString===day));
    b.append(make('span','',format.format(parsed)),make('strong','',String(parsed.getDate())));
    b.onclick=()=>goDay(dateString);box.append(b);
  }
}

interface Placed {event:PlannerEvent;start:number;end:number;lane:number;lanes:number}
function eventMinutes(iso:string,range:{start:string;end:string}):number{
  if(iso<=range.start)return 0;if(iso>=range.end)return 1440;
  const date=new Date(iso);return date.getHours()*60+date.getMinutes()+date.getSeconds()/60;
}
function placeEvents(events:PlannerEvent[]):Placed[]{
  const range=dayRange(day);
  const items=events.map(event=>{
    const start=eventMinutes(event.startAt,range);
    return {event,start,end:Math.min(1440,Math.max(start+12,eventMinutes(event.endAt,range))),lane:0,lanes:1};
  }).sort((a,b)=>a.start-b.start||a.end-b.end);
  let group:Placed[]=[],laneEnds:number[]=[],groupEnd=0;
  const finish=()=>{for(const item of group)item.lanes=laneEnds.length;group=[];laneEnds=[];groupEnd=0;};
  for(const item of items){
    if(group.length && item.start>=groupEnd)finish();
    let lane=laneEnds.findIndex(end=>end<=item.start);
    if(lane<0){lane=laneEnds.length;laneEnds.push(item.end);}else laneEnds[lane]=item.end;
    item.lane=lane;group.push(item);groupEnd=Math.max(groupEnd,item.end);
  }
  if(group.length)finish();return items;
}
function renderCalendar():void{
  if(!data)return;
  const date=new Date(dayRange(day).start);
  el('today-label').textContent=day===localDay()?'Сьогодні':'Календар';
  const dateLabel=fullDay.format(date);
  el('day-title').textContent=dateLabel.charAt(0).toUpperCase()+dateLabel.slice(1);
  input('date-picker').value=day;
  renderWeek();
  const count=data.events.length;
  el('calendar-count').textContent='Подій: '+count;
  el('calendar-zone').textContent=Intl.DateTimeFormat().resolvedOptions().timeZone;
  const allDay=el('all-day');allDay.replaceChildren(make('span','all-day-label','Увесь день'));
  const allEvents=data.events.filter(event=>event.allDay);
  if(!allEvents.length)allDay.append(make('span','muted','—'));
  for(const event of allEvents){
    const b=make('button','all-day-event',event.title);b.title=event.title;
    b.onclick=()=>selectEvent(event.id);allDay.append(b);
  }
  const grid=el('hour-grid');grid.replaceChildren();
  for(let hour=0;hour<24;hour++){
    const line=make('div','hour-line');line.append(make('span','hour-label',String(hour).padStart(2,'0')+':00'));
    line.ondblclick=()=>openEditor(undefined,hour);grid.append(line);
  }
  const layer=make('div','event-layer');
  for(const item of placeEvents(data.events.filter(event=>!event.allDay))){
    const {event,start,end,lane,lanes}=item;
    const block=make('button','event-block '+event.source+' '+event.status+(event.id===selected?' selected':''));
    block.style.top=(start*1.2)+'px';block.style.height=Math.max(22,(end-start)*1.2-2)+'px';
    block.style.left=`calc(${lane/lanes*100}% + 3px)`;block.style.width=`calc(${100/lanes}% - 6px)`;
    block.title=event.title+' · '+shortTime(event.startAt)+'–'+shortTime(event.endAt);
    block.setAttribute('aria-label',event.title+' '+shortTime(event.startAt)+' '+statuses[event.status]);
    block.append(make('span','event-title',event.title),make('span','event-time',shortTime(event.startAt)+' – '+shortTime(event.endAt)));
    block.onclick=()=>selectEvent(event.id);layer.append(block);
  }
  grid.append(layer);
  if(day===localDay()){
    const now=new Date(),line=make('div','now-line');
    line.style.top=((now.getHours()*60+now.getMinutes())*1.2)+'px';grid.append(line);
  }
  if(scrollToNow||lastDay!==day){
    const scroller=el('schedule-scroll');
    const minute=day===localDay()?new Date().getHours()*60+new Date().getMinutes():8*60;
    scroller.scrollTop=Math.max(0,minute*1.2-180);scrollToNow=false;lastDay=day;
  }
  renderDetail();
}
function renderDetail():void{
  const pane=el('detail-pane');
  const event=data?.events.find(item=>item.id===selected);
  if(!event){
    pane.replaceChildren();
    const empty=make('div','detail-empty');
    empty.append(make('span','','◷'),make('strong','','Оберіть подію'),make('p','','Перегляньте деталі й додайте власні примітки.'));
    pane.append(empty);lastSelected=null;return;
  }
  // Do not replace a focused notes field on a scheduler/sync refresh.
  if(lastSelected===event.id && draftNotes!==null && document.activeElement?.id==='detail-notes')return;
  pane.replaceChildren();
  lastSelected=event.id;
  const top=make('div','detail-header');
  top.append(make('span','pill',event.source==='google'?'Google Calendar':'Локальна'),
    make('span','pill '+(event.status==='fired'?'orange':event.status==='acknowledged'?'green':''),statuses[event.status]));
  pane.append(top,make('div','detail-title',event.title),make('div','detail-time',
    event.allDay?'Увесь день':dateTime(event.startAt)+' — '+dateTime(event.endAt)));
  if(event.description)pane.append(make('div','description',event.description));
  const label=make('label','','Примітки');label.htmlFor='detail-notes';pane.append(label);
  const field=make('textarea','note-area');field.id='detail-notes';field.placeholder='Додайте примітку…';field.value=draftNotes ?? event.notes;
  field.oninput=()=>{draftNotes=field.value;saved.disabled=false;};pane.append(field);
  const saved=make('button','primary small','Зберегти примітки');
  saved.disabled=draftNotes===null;
  saved.onclick=()=>void run(async()=>{await api.saveNotes(event.id,field.value);draftNotes=null;showToast('Примітки збережено');await reload();},saved);
  pane.append(saved);
  const footer=make('div','detail-footer');
  if(event.status==='fired'){
    const ack=make('button','primary ack-button','✓ Побачив');
    ack.onclick=()=>void run(async()=>{await api.acknowledge(event.id);showToast('Нагадування підтверджено');await reload();},ack);
    footer.append(ack);
  }else if(event.status==='acknowledged'&&event.acknowledgedAt){
    footer.append(make('p','muted','Підтверджено: '+dateTime(event.acknowledgedAt)));
  }
  if(event.source==='local'){
    const actions=make('div','detail-actions'),edit=make('button','secondary small','Редагувати'),del=make('button','secondary small danger','Видалити');
    edit.onclick=()=>openEditor(event);del.onclick=()=>{if(window.confirm('Видалити подію?'))void run(async()=>{await api.deleteEvent(event.id);selected=null;draftNotes=null;await reload();});};
    actions.append(edit,del);footer.append(actions);
  }
  pane.append(footer);
}
function reminderCard(event:PlannerEvent):HTMLElement{
  const card=make('article','reminder-list-card'),content=make('div','card-text');
  content.append(make('h3','',event.title),make('p','',dateTime(event.startAt)));
  if(event.notes||event.description)content.append(make('p','',event.notes || event.description));
  const open=make('button','secondary small','До події');
  open.onclick=()=>goDay(localDay(new Date(event.startAt)),event.id);
  const ack=make('button','primary','✓ Побачив');
  ack.onclick=()=>void run(async()=>{await api.acknowledge(event.id);await reload();},ack);
  card.append(content,open,ack);return card;
}
function renderReminders():void{
  const box=el('reminders-list');box.replaceChildren();
  const items=data?.outstanding ?? [];
  if(!items.length){box.append(make('div','empty-state','Немає непідтверджених нагадувань.'));return;}
  for(const event of items)box.append(reminderCard(event));
}
function localInput(date:Date):string{
  return localDay(date)+'T'+String(date.getHours()).padStart(2,'0')+':'+String(date.getMinutes()).padStart(2,'0');
}
function openEditor(event?:PlannerEvent,hour?:number):void{
  if(draftNotes!==null && !window.confirm('Відкинути незбережені примітки?'))return;
  editingId=event?.id;
  el('event-dialog-title').textContent=event?'Редагувати подію':'Нова подія';
  input('event-title').value=event?.title ?? '';
  const start=event?new Date(event.startAt):new Date(dayRange(day).start);
  if(!event){
    const now=new Date();
    if(hour!==undefined)start.setHours(hour,0,0,0);
    else if(day===localDay()){start.setHours(now.getHours(),Math.ceil(now.getMinutes()/15)*15,0,0);}
    else start.setHours(9,0,0,0);
  }
  const end=event?new Date(event.endAt):new Date(start.getTime()+60*60_000);
  input('event-start').value=localInput(start);input('event-end').value=localInput(end);
  input('event-all-day').checked=event?.allDay ?? false;
  textArea('event-description').value=event?.description ?? '';textArea('event-notes').value=event?.notes ?? '';
  el<HTMLDialogElement>('event-dialog').showModal();input('event-title').focus();
}
function renderSettingsStatus(s:Settings):void{
  el('google-status').textContent=s.googleConnected?'Підключено':'Не підключено';
  el('google-status').classList.toggle('green',s.googleConnected);
  button('sync-google').disabled=settingsBusy||!s.googleConnected;
  button('disconnect-google').disabled=settingsBusy||!s.googleConnected;
  button('connect-google').disabled=settingsBusy;
  el('google-sync-status').textContent=data?.syncError ?? (s.lastSyncAt?'Остання синхронізація: '+dateTime(s.lastSyncAt):'');
  el('webhook-status').textContent=s.webhookUrl && s.webhookSecretConfigured?'Увімкнено':'Вимкнено';
  el('webhook-status').classList.toggle('green',Boolean(s.webhookUrl&&s.webhookSecretConfigured));
  el('api-status').textContent=data?.apiStatus ?? 'Вимкнено';
  if(s.googleSecretConfigured)input('client-secret').placeholder='Збережено (введіть, щоб замінити)';
  if(s.webhookSecretConfigured)input('webhook-secret').placeholder='Збережено (введіть, щоб замінити)';
}
function fillSettings(s:Settings):void{
  input('client-id').value=s.googleClientId;input('client-secret').value='';
  input('webhook-url').value=s.webhookUrl;input('webhook-secret').value='';
  input('popup-enabled').checked=s.popupEnabled;input('repeat-minutes').value=String(s.repeatMinutes);
  input('api-enabled').checked=s.apiEnabled;input('launch-at-login').checked=s.launchAtLogin;
  renderSettingsStatus(s);
}
function currentPatch():SettingsPatch{
  const patch:SettingsPatch={
    googleClientId:input('client-id').value,webhookUrl:input('webhook-url').value,
    popupEnabled:input('popup-enabled').checked,repeatMinutes:input('repeat-minutes').valueAsNumber,
    apiEnabled:input('api-enabled').checked,launchAtLogin:input('launch-at-login').checked
  };
  if(input('client-secret').value)patch.googleClientSecret=input('client-secret').value;
  if(input('webhook-secret').value)patch.webhookSecret=input('webhook-secret').value;
  return patch;
}
async function saveSettings():Promise<void>{
  const s=await api.saveSettings(currentPatch());
  fillSettings(s);await reload();
}
async function googleAction(action:'connect'|'sync'|'disconnect'):Promise<void>{
  if(settingsBusy)return;
  settingsBusy=true;if(data)renderSettingsStatus(data.settings);
  try{
    if(action==='connect'){await saveSettings();showToast('Підтвердьте доступ у браузері');await api.connectGoogle();}
    if(action==='sync')await api.syncGoogle();
    if(action==='disconnect')await api.disconnectGoogle();
    showToast(action==='disconnect'?'Google відключено, кеш збережено':'Синхронізацію завершено');
  }catch(error){report(error);}finally{settingsBusy=false;await reload();}
}
el('nav-calendar').onclick=()=>{setView('calendar');void reload();};
el('nav-reminders').onclick=()=>setView('reminders');
el('nav-settings').onclick=()=>setView('settings');
button('previous-day').onclick=()=>goDay(shiftDay(day,-1));button('next-day').onclick=()=>goDay(shiftDay(day,1));
button('today-btn').onclick=()=>goDay(localDay());input('date-picker').onchange=()=>{if(input('date-picker').value)goDay(input('date-picker').value);};
button('new-event').onclick=()=>openEditor();
button('close-dialog').onclick=button('cancel-dialog').onclick=()=>el<HTMLDialogElement>('event-dialog').close();
el<HTMLFormElement>('event-form').onsubmit=event=>{
  event.preventDefault();
  void run(async()=>{
    const allDay=input('event-all-day').checked;
    let start=new Date(input('event-start').value),end=new Date(input('event-end').value);
    if(allDay){start.setHours(0,0,0,0);end.setHours(0,0,0,0);if(end<=start)end.setDate(end.getDate()+1);}
    const payload:EventInput={title:input('event-title').value,description:textArea('event-description').value,
      notes:textArea('event-notes').value,startAt:start.toISOString(),endAt:end.toISOString(),allDay};
    const saved=await api.saveEvent(payload,editingId);
    el<HTMLDialogElement>('event-dialog').close();draftNotes=null;day=localDay(new Date(saved.startAt));selected=saved.id;
    showToast('Подію збережено');await reload();
  });
};
button('save-settings').onclick=()=>void run(async()=>{await saveSettings();showToast('Налаштування збережено');},button('save-settings'));
button('connect-google').onclick=()=>void googleAction('connect');
button('disconnect-google').onclick=()=>void googleAction('disconnect');
button('sync-google').onclick=button('quick-sync').onclick=()=>void googleAction('sync');
button('copy-api-token').onclick=()=>void run(async()=>{await api.copyText(await api.getApiToken());showToast('Bearer-токен скопійовано');});
button('rotate-api-token').onclick=()=>{if(window.confirm('Старий токен перестане працювати. Продовжити?'))void run(async()=>{await api.copyText(await api.regenerateApiToken());showToast('Новий токен скопійовано');});};
api.onChanged(()=>void reload());
window.setInterval(()=>{if(view==='calendar')void reload();},60_000);
void reload();
