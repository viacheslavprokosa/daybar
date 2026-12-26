import { app, BrowserWindow, Menu, Tray, nativeImage, ipcMain, shell, clipboard, powerMonitor, type IpcMainInvokeEvent } from 'electron';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { randomBytes } from 'node:crypto';
import { chmodSync, mkdirSync } from 'node:fs';
import { Storage } from './storage';
import { KeychainSecrets } from './secrets';
import { GoogleCalendarClient } from './google';
import { Scheduler } from './scheduler';
import { NotificationManager } from './notifications';
import { WebhookService } from './webhooks';
import { ReadApi } from './http-api';
import { eventId, eventInput, notes, settingsPatch } from './validation';
import { dayRange } from '../shared/dates';
import type { Settings, SettingsPatch } from '../shared/model';

let mainWindow: BrowserWindow | null=null, reminderWindow: BrowserWindow | null=null;
let tray: Tray | null=null;
let quitting=false;
let storage: Storage, secrets: KeychainSecrets, google: GoogleCalendarClient;
let scheduler: Scheduler, notifications: NotificationManager, webhooks: WebhookService, api: ReadApi;
let syncTimer: ReturnType<typeof setInterval> | null=null;
let syncError: string | null=null;
const rendererDir=join(__dirname,'../renderer');
const mainFile=join(rendererDir,'index.html'), reminderFile=join(rendererDir,'reminder.html');
const allowedUrls=new Set([pathToFileURL(mainFile).href,pathToFileURL(reminderFile).href]);
const preload=join(__dirname,'preload.js');

function settings(): Settings {
  return {
    googleClientId:storage.setting('googleClientId') ?? '',
    googleConnected:google.connected(),
    googleSecretConfigured:Boolean(storage.setting('secret.google.clientSecret')),
    lastSyncAt:storage.setting('lastSyncAt'),
    webhookUrl:storage.setting('webhookUrl') ?? '',
    webhookSecretConfigured:Boolean(storage.setting('secret.webhook')),
    popupEnabled:storage.setting('popupEnabled')!=='false',
    repeatMinutes:Number(storage.setting('repeatMinutes') ?? 3),
    apiEnabled:storage.setting('apiEnabled')==='true',
    launchAtLogin:storage.setting('launchAtLogin')==='true',
  };
}
function notifyChanged(): void {
  const outstanding=storage.outstanding();
  notifications?.reconcile(new Set(outstanding.map(event=>event.id)));
  for(const win of [mainWindow,reminderWindow]) if(win && !win.isDestroyed())win.webContents.send('daybar:changed');
  if(reminderWindow && !reminderWindow.isDestroyed() && outstanding.length===0)reminderWindow.hide();
  updateTrayMenu();
}
function updateTrayMenu():void {
  if(!tray)return;
  const count=storage.outstanding().length;
  tray.setTitle(count ? String(count) : '');
  tray.setToolTip(count ? `Daybar · ${count} непідтверджених` : 'Daybar');
  tray.setContextMenu(Menu.buildFromTemplate([
    {label:'Відкрити Daybar',click:showPlanner},
    {label:'Нагадування'+(count?` (${count})`:''),click:showReminder,enabled:count>0},
    {label:'Синхронізувати Google Calendar',enabled:google.connected(),click:()=>void syncGoogle().catch(()=>{})},
    {type:'separator'},{label:'Вийти з Daybar',click:()=>app.quit()}
  ]));
}
function protectWindow(window: BrowserWindow):void {
  window.webContents.setWindowOpenHandler(()=>({action:'deny'}));
  window.webContents.on('will-navigate',event=>event.preventDefault());
  window.webContents.on('will-redirect',event=>event.preventDefault());
}
function createPlanner():BrowserWindow {
  const window=new BrowserWindow({
    width:1120,height:770,minWidth:860,minHeight:580,show:false,
    title:'Daybar',titleBarStyle:'hiddenInset',trafficLightPosition:{x:16,y:18},
    webPreferences:{preload,contextIsolation:true,nodeIntegration:false,sandbox:true}
  });
  protectWindow(window);
  void window.loadFile(mainFile);
  window.on('close',event=>{if(!quitting){event.preventDefault();window.hide();}});
  window.on('closed',()=>{mainWindow=null;});
  mainWindow=window;return window;
}
function showPlanner():void {
  const window=mainWindow ?? createPlanner();
  if(window.isMinimized())window.restore();
  window.show();window.focus();
}
function showReminder():void {
  if(!storage.outstanding().length)return;
  if(!reminderWindow || reminderWindow.isDestroyed()){
    reminderWindow=new BrowserWindow({
      width:460,height:440,minWidth:380,minHeight:250,show:false,title:'Daybar — нагадування',
      alwaysOnTop:true,resizable:true,skipTaskbar:true,
      webPreferences:{preload,contextIsolation:true,nodeIntegration:false,sandbox:true}
    });
    protectWindow(reminderWindow);
    void reminderWindow.loadFile(reminderFile);
    reminderWindow.on('close',event=>{if(!quitting){event.preventDefault();reminderWindow?.hide();}});
    reminderWindow.on('closed',()=>{reminderWindow=null;});
  }
  reminderWindow.show();reminderWindow.focus();
  reminderWindow.webContents.send('daybar:changed');
}
function ack(id:string){
  const event=storage.acknowledge(id);
  notifications.clear(id);notifyChanged();void webhooks.flush();
  return event;
}
function token():string {
  const existing=secrets.get('apiToken');
  if(existing)return existing;
  const generated=randomBytes(32).toString('base64url');
  secrets.set('apiToken',generated);return generated;
}
async function configureApi():Promise<void>{
  if(settings().apiEnabled){token();await api.start();}
  else api.stop();
}
async function syncGoogle():Promise<Settings> {
  try {
    await google.sync();syncError=null;
    // Changed schedule can contain due events; check immediately.
    scheduler.tick();
    void webhooks.flush();
    return settings();
  } catch(error) {
    syncError=error instanceof Error?error.message:'Google synchronization failed';
    throw error;
  } finally { notifyChanged(); }
}
async function applySettings(patch: SettingsPatch):Promise<Settings>{
  const prev=settings();
  const clientChanged=patch.googleClientId!==undefined && patch.googleClientId!==prev.googleClientId;
  if(patch.googleClientSecret!==undefined && patch.googleClientSecret!=='' )secrets.set('google.clientSecret',patch.googleClientSecret);
  if(clientChanged){
    google.disconnect();storage.setSetting('googleClientId',patch.googleClientId!);syncError=null;
  }
  const webhookChanged=(patch.webhookUrl!==undefined && patch.webhookUrl!==prev.webhookUrl) || patch.webhookSecret!==undefined;
  if(patch.webhookSecret!==undefined){
    if(patch.webhookSecret)secrets.set('webhook',patch.webhookSecret); else secrets.remove('webhook');
  }
  if(webhookChanged){webhooks.invalidate();storage.cancelDeliveries();}
  if(patch.webhookUrl!==undefined)storage.setSetting('webhookUrl',patch.webhookUrl);
  for(const key of ['popupEnabled','repeatMinutes','apiEnabled','launchAtLogin'] as const){
    const value=patch[key];if(value!==undefined)storage.setSetting(key,String(value));
  }
  if(patch.launchAtLogin!==undefined && process.platform==='darwin')app.setLoginItemSettings({openAtLogin:patch.launchAtLogin});
  await configureApi();notifyChanged();return settings();
}
function handle(channel: string, fn:(...args: unknown[])=>unknown):void {
  ipcMain.handle('daybar:'+channel,(event:IpcMainInvokeEvent,...args:unknown[])=>{
    if(!event.senderFrame||!allowedUrls.has(event.senderFrame.url))throw new Error('Untrusted request');
    return fn(...args);
  });
}
function registerIpc():void {
  handle('getDay',day=>{
    if(typeof day!=='string')throw new Error('Invalid day');
    const range=dayRange(day);
    return {events:storage.list(range.start,range.end),outstanding:storage.outstanding(),settings:settings(),syncError,apiStatus:api.status};
  });
  handle('saveEvent',(input,id)=>{
    const event=storage.saveLocal(eventInput(input),id===undefined?undefined:eventId(id));
    if(event.status!=='fired')notifications.clear(event.id);
    scheduler.tick();notifyChanged();void webhooks.flush();return storage.get(event.id) ?? event;
  });
  handle('saveNotes',(id,value)=>{const event=storage.saveNotes(eventId(id),notes(value));notifyChanged();void webhooks.flush();return event;});
  handle('acknowledge',id=>ack(eventId(id)));
  handle('deleteEvent',id=>{const key=eventId(id);storage.deleteLocal(key);notifications.clear(key);notifyChanged();});
  handle('getSettings',settings);
  handle('saveSettings',patch=>applySettings(settingsPatch(patch)));
  handle('connectGoogle',async()=>{await google.connect();notifyChanged();return syncGoogle();});
  handle('disconnectGoogle',()=>{google.disconnect();syncError=null;notifyChanged();return settings();});
  handle('syncGoogle',syncGoogle);
  handle('getApiToken',token);
  handle('regenerateApiToken',()=>{const generated=randomBytes(32).toString('base64url');secrets.set('apiToken',generated);return generated;});
  handle('copyText',value=>{if(typeof value!=='string'||value.length>100_000)throw new Error('Invalid text');clipboard.writeText(value);});
  handle('listOutstanding',()=>storage.outstanding());
  handle('openPlanner',showPlanner);
}

if (!app.requestSingleInstanceLock()) {
  app.quit();
} else {
  app.on('second-instance',showPlanner);
  app.on('window-all-closed',()=>{/* tray keeps process alive */});
  app.on('activate',()=>{if(storage)showPlanner();});
  app.on('before-quit',()=>{
    quitting=true;
    scheduler?.stop();webhooks?.stop();api?.stop();notifications?.clearAll();
    if(syncTimer)clearInterval(syncTimer);
    tray?.destroy();
    // In-flight network requests are terminated when the app exits; queued deliveries persist.
  });
  void app.whenReady().then(async()=>{
    if(process.platform==='darwin')app.dock?.hide();
    mkdirSync(app.getPath('userData'),{recursive:true,mode:0o700});
    chmodSync(app.getPath('userData'),0o700);
    storage=new Storage(join(app.getPath('userData'),'daybar.sqlite'));
    secrets=new KeychainSecrets(storage);
    google=new GoogleCalendarClient(storage,secrets,url=>shell.openExternal(url));
    api=new ReadApi(storage,token);
    webhooks=new WebhookService(storage,secrets);
    notifications=new NotificationManager(id=>{try{ack(id);}catch(error){console.error(error);}},showReminder,()=>settings().popupEnabled);
    scheduler=new Scheduler(storage,()=>settings().repeatMinutes,event=>notifications.show(event),notifyChanged);
    registerIpc();
    const image=nativeImage.createFromPath(join(__dirname,'../../assets/trayTemplate.png'));image.setTemplateImage(true);
    tray=new Tray(image);
    updateTrayMenu();
    tray.on('double-click',showPlanner);
    // macOS menu bar icon opens its native menu on click.
    powerMonitor.on('resume',()=>{scheduler.tick();if(google.connected())void syncGoogle().catch(()=>{});});
    try{await configureApi();}catch(error){api.status='Помилка запуску API';console.error(error);}
    scheduler.start();webhooks.start();
    if(google.connected())void syncGoogle().catch(()=>{});
    syncTimer=setInterval(()=>{if(google.connected())void syncGoogle().catch(()=>{});},5*60_000);
    // Main window is created lazily from the tray; no Dock icon.
  }).catch(error=>{console.error(error);app.quit();});
}
