import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { Storage } from '../src/main/storage';
import { Scheduler } from '../src/main/scheduler';
import { signWebhook, retryDelayMs, WebhookService } from '../src/main/webhooks';
import { validBearer, ReadApi } from '../src/main/http-api';
import { dayRange, localDay, shiftDay } from '../src/shared/dates';
import { eventInput, settingsPatch } from '../src/main/validation';
import type { EventInput, ImportedEvent, PlannerEvent } from '../src/shared/model';

const input:EventInput={
  title:'Planning',description:'Original description',notes:'My notes',
  startAt:'2026-12-26T10:00:00.000Z',endAt:'2026-12-26T11:00:00.000Z',allDay:false
};
const now='2026-12-26T10:00:00.000Z';
const url='https://example.com/webhook';
function fixture():Storage{
  const db=new Storage(':memory:');
  db.setSetting('webhookUrl',url);
  db.setSetting('secret.webhook','encrypted-in-real-app');
  return db;
}

test('date boundaries are local and reject invalid days',()=>{
  const range=dayRange('2026-12-26');
  assert.equal(localDay(new Date(range.start)),'2026-12-26');
  assert.equal(localDay(new Date(range.end)),'2026-12-27');
  assert.equal(shiftDay('2026-12-31',1),'2027-01-01');
  assert.throws(()=>dayRange('2026-02-31'));
});

test('local creation and updates enqueue exactly one immutable webhook each',()=>{
  const db=fixture();
  const event=db.saveLocal(input,undefined,now);
  assert.equal(event.status,'pending');
  assert.equal(db.pendingDeliveries(now).length,1);
  db.saveLocal(input,event.id,now);
  assert.equal(db.pendingDeliveries(now).length,1);
  db.saveNotes(event.id,'Updated',now);
  db.saveNotes(event.id,'Updated',now);
  const rows=db.pendingDeliveries(now);
  assert.equal(rows.length,2);
  assert.equal(JSON.parse(rows[0]!.payload).event.notes,'My notes');
  assert.equal(JSON.parse(rows[1]!.payload).type,'event.updated');
  db.close();
});

test('Google repeated sync preserves local notes and acknowledgement; changed start resets status',()=>{
  const db=fixture();
  const google:ImportedEvent={id:'abc',title:'Meeting',description:'Description',startAt:input.startAt,endAt:input.endAt,allDay:false};
  const from='2026-12-25T00:00:00.000Z',to='2026-12-28T00:00:00.000Z';
  assert.equal(db.importGoogle([google],from,to,now),1);
  db.saveNotes('google:abc','Personal',now);
  db.markAlert('google:abc',now);
  db.acknowledge('google:abc',now);
  assert.equal(db.importGoogle([google],from,to,now),0);
  assert.equal(db.get('google:abc')?.notes,'Personal');
  assert.equal(db.get('google:abc')?.status,'acknowledged');
  const moved={...google,startAt:'2026-12-26T12:00:00.000Z',endAt:'2026-12-26T13:00:00.000Z'};
  db.importGoogle([moved],from,to,now);
  assert.equal(db.get('google:abc')?.status,'pending');
  assert.equal(db.get('google:abc')?.notes,'Personal');
  db.importGoogle([],from,to,now);
  assert.equal(db.get('google:abc'),undefined);
  assert.equal(db.list(from,to).length,0);
  db.importGoogle([moved],from,to,now);
  assert.equal(db.get('google:abc')?.notes,'Personal');
  db.close();
});
test('Google snapshot outside range does not remove other cached events',()=>{
  const db=fixture();
  const event:ImportedEvent={id:'x',title:'Outside',description:'',startAt:'2026-12-23T09:00:00.000Z',endAt:'2026-12-23T10:00:00.000Z',allDay:false};
  db.importGoogle([event],'2026-12-22T00:00:00.000Z','2026-12-24T00:00:00.000Z',now);
  db.importGoogle([],'2026-12-26T00:00:00.000Z','2026-12-27T00:00:00.000Z',now);
  assert.ok(db.get('google:x'));db.close();
});

test('scheduler fires once, repeats after interval, and acknowledgement prevents repeats/webhook duplication',()=>{
  const db=fixture();
  const event=db.saveLocal(input,undefined,now);
  const alerts:PlannerEvent[]=[];
  const scheduler=new Scheduler(db,()=>3,event=>alerts.push(event),()=>{});
  scheduler.tick(new Date('2026-12-26T09:59:00Z'));assert.equal(alerts.length,0);
  scheduler.tick(new Date(now));assert.equal(alerts.length,1);assert.equal(db.get(event.id)?.status,'fired');
  scheduler.tick(new Date('2026-12-26T10:02:00Z'));assert.equal(alerts.length,1);
  scheduler.tick(new Date('2026-12-26T10:03:00Z'));assert.equal(alerts.length,2);
  db.acknowledge(event.id,'2026-12-26T10:03:30.000Z');
  db.acknowledge(event.id,'2026-12-26T10:04:30.000Z');
  scheduler.tick(new Date('2026-12-26T10:07:00Z'));
  assert.equal(alerts.length,2);
  assert.equal(db.outstanding().length,0);
  const kinds=db.pendingDeliveries('2026-12-26T11:00:00.000Z').map(row=>JSON.parse(row.payload).type);
  assert.deepEqual(kinds,['event.created','event.fired','event.acknowledged']);
  db.close();
});
test('all-day and stale pending events do not trigger; catch-up events do',()=>{
  const db=fixture();
  db.saveLocal({...input,allDay:true},undefined,now);
  db.saveLocal({...input,startAt:'2026-12-24T10:00:00.000Z',endAt:'2026-12-24T11:00:00.000Z'},undefined,now);
  const recent=db.saveLocal({...input,startAt:'2026-12-26T09:00:00.000Z'},undefined,now);
  let alerts:string[]=[];
  const scheduler=new Scheduler(db,()=>3,event=>alerts.push(event.id),()=>{});
  scheduler.tick(new Date(now));
  assert.deepEqual(alerts,[recent.id]);db.close();
});
test('signed webhook uses exact bytes and retry backoff',()=>{
  const body='{"x":"тест"}',timestamp='123',secret='test-secret';
  assert.equal(signWebhook(secret,timestamp,body),'sha256='+createHmac('sha256',secret).update(timestamp+'.'+body).digest('hex'));
  assert.equal(retryDelayMs(1),30_000);
  assert.equal(retryDelayMs(2),60_000);
  assert.equal(retryDelayMs(99),24*60*60_000);
});
test('webhook worker sends HMAC header, persists delivery on success',async()=>{
  const db=fixture();
  const event=db.saveLocal(input,undefined,now);
  let received:RequestInit | undefined;
  let observedUrl='';
  let done!:()=>void;
  const sent=new Promise<void>(resolve=>{done=resolve;});
  const fetchMock:typeof fetch=async (target,options)=>{
    observedUrl=String(target);received=options;done();
    return new Response(null,{status:204});
  };
  const secret='very-secret-for-webhook';
  const worker=new WebhookService(db,{get:()=>secret,set:()=>{},remove:()=>{}},fetchMock);
  worker.start();await sent;await new Promise(r=>setImmediate(r));worker.stop();
  assert.equal(observedUrl,url);
  const headers=new Headers(received?.headers);
  const body=String(received?.body);
  assert.equal(JSON.parse(body).event.id,event.id);
  assert.equal(headers.get('X-Daybar-Signature'),signWebhook(secret,headers.get('X-Daybar-Timestamp')!,body));
  assert.equal(db.pendingDeliveries(new Date().toISOString()).length,0);db.close();
});

test('webhook failures remain queued for later retry',async()=>{
  const db=fixture();
  db.saveLocal(input,undefined,now);
  let done!:()=>void;const sent=new Promise<void>(resolve=>{done=resolve;});
  const fetchMock:typeof fetch=async()=>{done();return new Response(null,{status:503});};
  const worker=new WebhookService(db,{get:()=> 'secret',set:()=>{},remove:()=>{}},fetchMock);
  worker.start();await sent;await new Promise(r=>setImmediate(r));worker.stop();
  assert.equal(db.pendingDeliveries(new Date().toISOString()).length,0);
  const rows=db.pendingDeliveries(new Date(Date.now()+60_000).toISOString());
  assert.equal(rows.length,1);assert.equal(rows[0]!.attempts,1);db.close();
});
test('local API auth is strict and endpoint returns only today',async()=>{
  assert.equal(validBearer('Bearer a','a'),true);
  assert.equal(validBearer('Bearer b','a'),false);
  assert.equal(validBearer(undefined,'a'),false);
  const db=fixture(),range=dayRange(localDay());
  db.saveLocal({...input,title:'Today',startAt:range.start,endAt:range.end});
  const port=18579;
  const server=new ReadApi(db,()=> 'test-token',port);
  await server.start();
  try{
    assert.match(server.status,/http:/);
    const endpoint=`http://127.0.0.1:${port}/events/today`;
    assert.equal((await fetch(endpoint)).status,401);
    assert.equal((await fetch(endpoint,{headers:{Authorization:'Bearer wrong'}})).status,401);
    const res=await fetch(endpoint,{headers:{Authorization:'Bearer test-token'}});
    assert.equal(res.status,200);assert.equal((await res.json() as {events:PlannerEvent[]}).events[0]?.title,'Today');
  }finally{server.stop();db.close();}
});
test('validation rejects invalid dates, secret and unsecured webhooks',()=>{
  assert.throws(()=>eventInput({...input,endAt:input.startAt}));
  assert.throws(()=>settingsPatch({webhookUrl:'http://example.com'}));
  assert.throws(()=>settingsPatch({webhookSecret:'short'}));
  assert.throws(()=>settingsPatch({repeatMinutes:0}));
  assert.equal(settingsPatch({webhookUrl:'https://example.com/'}).webhookUrl,'https://example.com/');
});

test('Google OAuth uses loopback, state and PKCE; imports paginated calendar events',async()=>{
  const {GoogleCalendarClient}=await import('../src/main/google.js');
  const db=fixture();
  db.setSetting('googleClientId','desktop-test.apps.googleusercontent.com');
  const secretMap=new Map<string,string>();
  let authUrl:URL|undefined,requestCount=0,verifierCheck=false;
  const request:typeof fetch=async(target,options)=>{
    const u=new URL(String(target));
    if(u.hostname==='oauth2.googleapis.com'){
      const params=options?.body as URLSearchParams;
      const verifier=params.get('code_verifier')!;
      verifierCheck=(await import('node:crypto')).createHash('sha256').update(verifier).digest('base64url')===authUrl?.searchParams.get('code_challenge');
      assert.equal(params.get('code'),'test-authorization-code');
      assert.equal(params.get('redirect_uri'),authUrl?.searchParams.get('redirect_uri'));
      return Response.json({access_token:'test-access-token',refresh_token:'test-refresh',expires_in:3600});
    }
    assert.equal(u.pathname,'/calendar/v3/calendars/primary/events');
    assert.equal(new Headers(options?.headers).get('Authorization'),'Bearer test-access-token');
    assert.equal(u.searchParams.get('singleEvents'),'true');
    requestCount++;
    const today=localDay(),tomorrow=shiftDay(today,1);
    if(requestCount===1)return Response.json({
      items:[{id:'one',summary:'All day',start:{date:today},end:{date:tomorrow}}],nextPageToken:'next'
    });
    assert.equal(u.searchParams.get('pageToken'),'next');
    return Response.json({items:[{id:'two',summary:'Appointment',start:{dateTime:`${today}T10:00:00Z`},end:{dateTime:`${today}T11:00:00Z`}}]});
  };
  const secretStore={get:(key:string)=>secretMap.get(key)??null,
    set:(key:string,value:string)=>{secretMap.set(key,value);db.setSetting('secret.'+key,'encrypted');},
    remove:(key:string)=>{secretMap.delete(key);db.removeSetting('secret.'+key);}};
  const google=new GoogleCalendarClient(db,secretStore,async(url)=>{
    authUrl=new URL(url);
    const callback=new URL(authUrl.searchParams.get('redirect_uri')!);
    assert.equal(callback.hostname,'127.0.0.1');
    assert.equal(authUrl.searchParams.get('code_challenge_method'),'S256');
    assert.equal(authUrl.searchParams.get('scope'),'https://www.googleapis.com/auth/calendar.events.readonly');
    callback.searchParams.set('state','incorrect');
    assert.equal((await fetch(callback)).status,400);
    callback.searchParams.set('state',authUrl.searchParams.get('state')!);
    callback.searchParams.set('code','test-authorization-code');
    assert.equal((await fetch(callback)).status,200);
  },request);
  await google.connect();
  assert.ok(verifierCheck);assert.ok(google.connected());
  assert.equal(await google.sync(),2);
  assert.equal(requestCount,2);
  assert.equal(db.get('google:one')?.allDay,true);
  assert.equal(db.get('google:two')?.title,'Appointment');
  google.disconnect();assert.equal(google.connected(),false);assert.ok(db.get('google:one'));
  db.close();
});
test('SQLite persists acknowledged status and queued deliveries on restart',async()=>{
  const {mkdtempSync,rmSync}=await import('node:fs');
  const {tmpdir}=await import('node:os');const {join}=await import('node:path');
  const dir=mkdtempSync(join(tmpdir(),'daybar-test-'));const path=join(dir,'test.sqlite');
  let db=new Storage(path);
  try{
    db.setSetting('webhookUrl',url);db.setSetting('secret.webhook','encrypted');
    const event=db.saveLocal(input,undefined,now);
    db.markAlert(event.id,now);db.acknowledge(event.id,now);db.close();
    db=new Storage(path);
    assert.equal(db.get(event.id)?.status,'acknowledged');
    assert.equal(db.pendingDeliveries(now).length,3);
  }finally{db.close();rmSync(dir,{recursive:true,force:true});}
});
