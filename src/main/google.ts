import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import { createServer } from 'node:http';
import type { AddressInfo } from 'node:net';
import { dayRange, localDay, normalizeDate, shiftDay } from '../shared/dates';
import type { ImportedEvent } from '../shared/model';
import type { SecretStore } from './secrets';
import { Storage } from './storage';

interface Tokens { accessToken: string; refreshToken: string; expiresAt: number }
interface GoogleTokenResponse { access_token?: string; refresh_token?: string; expires_in?: number; error?: string }
interface GoogleEvent {
  id?: string;
  status?: string;
  summary?: string;
  description?: string;
  start?: { date?: string; dateTime?: string };
  end?: { date?: string; dateTime?: string };
}
interface GooglePage { items?: GoogleEvent[]; nextPageToken?: string }
const SCOPE='https://www.googleapis.com/auth/calendar.events.readonly';
const TOKEN_URL='https://oauth2.googleapis.com/token';
const REQUEST_TIMEOUT=20_000;

function equal(a: string, b: string): boolean {
  const x=Buffer.from(a),y=Buffer.from(b);
  return x.length===y.length && timingSafeEqual(x,y);
}
function toImported(item: GoogleEvent): ImportedEvent | undefined {
  if (!item.id || item.status==='cancelled') return undefined;
  const allDay=Boolean(item.start?.date);
  const a=allDay && item.start?.date ? dayRange(item.start.date).start : item.start?.dateTime;
  const b=allDay && item.end?.date ? dayRange(item.end.date).start : item.end?.dateTime;
  if (!a || !b) return undefined;
  const startAt=normalizeDate(a),endAt=normalizeDate(b);
  if(endAt<=startAt) return undefined;
  return { id:item.id,title:item.summary || 'Без назви',description:item.description || '',startAt,endAt,allDay };
}

export class GoogleCalendarClient {
  private operation: Promise<number> | null = null;
  private connecting=false;
  private generation=0;
  constructor(private readonly storage: Storage,private readonly secrets: SecretStore,
    private readonly openBrowser: (url: string)=>Promise<void>,private readonly request=fetch) {}

  connected(): boolean { return Boolean(this.storage.setting('secret.google.tokens')); }
  disconnect(): void {
    this.generation++;
    this.secrets.remove('google.tokens'); this.storage.removeSetting('lastSyncAt');
  }
  private readTokens(): Tokens {
    const raw=this.secrets.get('google.tokens');
    if(!raw) throw new Error('Google Calendar is not connected');
    return JSON.parse(raw) as Tokens;
  }
  private async exchange(data: URLSearchParams, priorRefresh?: string): Promise<Tokens> {
    const clientId=this.storage.setting('googleClientId');
    if(!clientId) throw new Error('Google OAuth client ID is missing');
    data.set('client_id',clientId);
    const secret=this.secrets.get('google.clientSecret');
    if(secret) data.set('client_secret',secret);
    const response=await this.request(TOKEN_URL,{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:data,signal:AbortSignal.timeout(REQUEST_TIMEOUT),redirect:'error'});
    const result=await response.json() as GoogleTokenResponse;
    if(!response.ok || !result.access_token) throw new Error(`Google OAuth failed (${result.error ?? response.status})`);
    const refreshToken=result.refresh_token || priorRefresh;
    if(!refreshToken) throw new Error('Google did not return an offline refresh token; reconnect and grant access');
    return {accessToken:result.access_token,refreshToken,expiresAt:Date.now()+(result.expires_in || 3600)*1000};
  }

  async connect(): Promise<void> {
    if(this.connecting) throw new Error('Google authorization is already running');
    if(!this.storage.setting('googleClientId')) throw new Error('Enter a Desktop app OAuth client ID first');
    this.connecting=true;
    const generation=++this.generation;
    const state=randomBytes(32).toString('base64url');
    const verifier=randomBytes(64).toString('base64url');
    const challenge=createHash('sha256').update(verifier).digest('base64url');
    let resolveCode!: (code: string)=>void, rejectCode!: (err: Error)=>void;
    const codePromise=new Promise<string>((resolve,reject)=>{resolveCode=resolve;rejectCode=reject;});
    // Attach early to prevent an unhandled rejection before the browser opens.
    void codePromise.catch(()=>{});
    const server=createServer((req,res)=>{
      const url=new URL(req.url ?? '/', 'http://127.0.0.1');
      if(req.method!=='GET'||url.pathname!=='/') {res.writeHead(404).end();return;}
      if(!equal(url.searchParams.get('state') ?? '',state)) {res.writeHead(400).end('Invalid state');return;}
      if(url.searchParams.has('error')) {res.writeHead(400).end('Authorization cancelled. Return to Daybar.');rejectCode(new Error('Google authorization cancelled'));return;}
      const code=url.searchParams.get('code');
      if(!code){res.writeHead(400).end('Missing authorization code');return;}
      res.writeHead(200,{'Content-Type':'text/html; charset=utf-8','Cache-Control':'no-store','Content-Security-Policy':"default-src 'none'"});
      res.end('<html lang="en"><title>Daybar</title><p>Authorization received. You can close this tab and return to Daybar.</p></html>');
      resolveCode(code);
    });
    let timer: ReturnType<typeof setTimeout> | undefined;
    try {
      await new Promise<void>((resolve,reject)=>{server.once('error',reject);server.listen(0,'127.0.0.1',()=>resolve());});
      const address=server.address() as AddressInfo;
      const redirectUri=`http://127.0.0.1:${address.port}`;
      const auth=new URL('https://accounts.google.com/o/oauth2/v2/auth');
      auth.search=new URLSearchParams({
        client_id:this.storage.setting('googleClientId')!,redirect_uri:redirectUri,response_type:'code',
        scope:SCOPE,access_type:'offline',prompt:'consent',state,code_challenge:challenge,code_challenge_method:'S256'
      }).toString();
      timer=setTimeout(()=>rejectCode(new Error('Google authorization timed out')),5*60_000);
      await this.openBrowser(auth.toString());
      const code=await codePromise;
      const tokens=await this.exchange(new URLSearchParams({code,code_verifier:verifier,redirect_uri:redirectUri,grant_type:'authorization_code'}));
      if(generation!==this.generation) throw new Error('Google connection changed during authorization');
      this.secrets.set('google.tokens',JSON.stringify(tokens));
    } finally { if(timer) clearTimeout(timer); server.closeAllConnections();server.close();this.connecting=false; }
  }
  private async accessToken(generation: number, force=false): Promise<string> {
    let tokens=this.readTokens();
    if(force || tokens.expiresAt<=Date.now()+60_000){
      tokens=await this.exchange(new URLSearchParams({grant_type:'refresh_token',refresh_token:tokens.refreshToken}),tokens.refreshToken);
      if(generation!==this.generation) throw new Error('Google connection changed during refresh');
      this.secrets.set('google.tokens',JSON.stringify(tokens));
    }
    return tokens.accessToken;
  }
  sync(): Promise<number> {
    if(this.operation) return this.operation;
    const generation=this.generation;
    this.operation=this.doSync(generation).finally(()=>{this.operation=null;});
    return this.operation;
  }
  private async doSync(generation: number): Promise<number> {
    const today=localDay();
    const start=dayRange(shiftDay(today,-7)).start;
    const end=dayRange(shiftDay(today,31)).start;
    let token=await this.accessToken(generation);
    const events: ImportedEvent[]=[];
    let pageToken: string | undefined;
    do {
      const url=new URL('https://www.googleapis.com/calendar/v3/calendars/primary/events');
      url.search=new URLSearchParams({timeMin:start,timeMax:end,singleEvents:'true',showDeleted:'false',maxResults:'2500',orderBy:'startTime',...(pageToken?{pageToken}:{})}).toString();
      const request=()=>this.request(url,{headers:{Authorization:`Bearer ${token}`},signal:AbortSignal.timeout(REQUEST_TIMEOUT),redirect:'error'});
      let response=await request();
      if(response.status===401){token=await this.accessToken(generation,true);response=await request();}
      if(!response.ok) throw new Error(`Google Calendar API: HTTP ${response.status}`);
      const result=await response.json() as GooglePage;
      for(const row of result.items ?? []){const item=toImported(row);if(item)events.push(item);}
      pageToken=result.nextPageToken;
    } while(pageToken);
    if(generation!==this.generation) throw new Error('Google connection changed during sync');
    // No DB changes until every page has been successfully received.
    const changed=this.storage.importGoogle(events,start,end);
    this.storage.setSetting('lastSyncAt',new Date().toISOString());
    return changed;
  }
}
