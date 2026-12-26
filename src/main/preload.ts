import { contextBridge, ipcRenderer } from 'electron';
import type { PlannerAPI } from '../shared/model';

const invoke=(name:string,...args:unknown[])=>ipcRenderer.invoke('daybar:'+name,...args);
const api:PlannerAPI={
  getDay:day=>invoke('getDay',day),
  saveEvent:(input,id)=>invoke('saveEvent',input,id),
  saveNotes:(id,notes)=>invoke('saveNotes',id,notes),
  acknowledge:id=>invoke('acknowledge',id),
  deleteEvent:id=>invoke('deleteEvent',id),
  getSettings:()=>invoke('getSettings'),
  saveSettings:patch=>invoke('saveSettings',patch),
  connectGoogle:()=>invoke('connectGoogle'),
  disconnectGoogle:()=>invoke('disconnectGoogle'),
  syncGoogle:()=>invoke('syncGoogle'),
  getApiToken:()=>invoke('getApiToken'),
  regenerateApiToken:()=>invoke('regenerateApiToken'),
  copyText:value=>invoke('copyText',value),
  listOutstanding:()=>invoke('listOutstanding'),
  openPlanner:()=>invoke('openPlanner'),
  onChanged:listener=>{
    const handler=()=>listener();
    ipcRenderer.on('daybar:changed',handler);
    return ()=>ipcRenderer.removeListener('daybar:changed',handler);
  }
};
contextBridge.exposeInMainWorld('daybar',api);
