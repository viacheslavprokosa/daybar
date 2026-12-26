import { createServer, type Server } from 'node:http';
import { timingSafeEqual } from 'node:crypto';
import { dayRange, localDay } from '../shared/dates';
import { API_PORT } from '../shared/model';
import type { Storage } from './storage';

export function validBearer(header: string | undefined,token: string): boolean {
  if(!header?.startsWith('Bearer ')||!token)return false;
  const offered=Buffer.from(header.slice(7)),expected=Buffer.from(token);
  return offered.length===expected.length && timingSafeEqual(offered,expected);
}
export class ReadApi {
  private server: Server | null=null;
  status='Вимкнено';
  constructor(private readonly storage: Storage,private readonly token: ()=>string,private readonly port=API_PORT){}
  async start(): Promise<void> {
    if(this.server)return;
    const server=createServer((req,res)=>{
      res.setHeader('Cache-Control','no-store');
      res.setHeader('Content-Type','application/json; charset=utf-8');
      res.setHeader('X-Content-Type-Options','nosniff');
      const fail=(status: number,error: string)=>{res.statusCode=status;res.end(JSON.stringify({error}));};
      try {
        if(req.headers.host!==`127.0.0.1:${this.port}` && req.headers.host!==`localhost:${this.port}`)return fail(400,'Invalid host');
        if(!validBearer(req.headers.authorization,this.token())){res.setHeader('WWW-Authenticate','Bearer');return fail(401,'Unauthorized');}
        if(req.method!=='GET'||req.url!=='/events/today')return fail(404,'Not found');
        const range=dayRange(localDay());
        res.end(JSON.stringify({date:range.day,timeZone:Intl.DateTimeFormat().resolvedOptions().timeZone,events:this.storage.list(range.start,range.end)}));
      } catch {fail(500,'Internal error');}
    });
    this.server=server;
    try{
      await new Promise<void>((resolve,reject)=>{server.once('error',reject);server.listen(this.port,'127.0.0.1',()=>resolve());});
      this.status=`http://127.0.0.1:${this.port}/events/today`;
    }catch(error){this.server=null;this.status=`Помилка API: ${error instanceof Error?error.message:'невідома'}`;server.close();}
  }
  stop(): void {this.server?.closeAllConnections();this.server?.close();this.server=null;this.status='Вимкнено';}
}
