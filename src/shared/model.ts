export type EventSource = 'local' | 'google';
export type EventStatus = 'pending' | 'fired' | 'acknowledged';
export type WebhookType = 'event.created' | 'event.updated' | 'event.fired' | 'event.acknowledged';

export interface PlannerEvent {
  id: string;
  source: EventSource;
  title: string;
  description: string;
  notes: string;
  startAt: string;
  endAt: string;
  allDay: boolean;
  status: EventStatus;
  firedAt: string | null;
  acknowledgedAt: string | null;
  lastAlertAt: string | null;
  updatedAt: string;
}

export interface EventInput {
  title: string;
  description: string;
  notes: string;
  startAt: string;
  endAt: string;
  allDay: boolean;
}

export interface ImportedEvent {
  id: string;
  title: string;
  description: string;
  startAt: string;
  endAt: string;
  allDay: boolean;
}

export interface Settings {
  googleClientId: string;
  googleConnected: boolean;
  googleSecretConfigured: boolean;
  lastSyncAt: string | null;
  webhookUrl: string;
  webhookSecretConfigured: boolean;
  popupEnabled: boolean;
  repeatMinutes: number;
  apiEnabled: boolean;
  launchAtLogin: boolean;
}

export interface SettingsPatch {
  googleClientId?: string;
  googleClientSecret?: string;
  webhookUrl?: string;
  webhookSecret?: string;
  popupEnabled?: boolean;
  repeatMinutes?: number;
  apiEnabled?: boolean;
  launchAtLogin?: boolean;
}

export interface DayRange { day: string; start: string; end: string }
export interface DayView { events: PlannerEvent[]; outstanding: PlannerEvent[]; settings: Settings; syncError: string | null; apiStatus: string }
export interface PlannerAPI {
  getDay(day: string): Promise<DayView>;
  saveEvent(input: EventInput, id?: string): Promise<PlannerEvent>;
  saveNotes(id: string, notes: string): Promise<PlannerEvent>;
  acknowledge(id: string): Promise<PlannerEvent>;
  deleteEvent(id: string): Promise<void>;
  getSettings(): Promise<Settings>;
  saveSettings(patch: SettingsPatch): Promise<Settings>;
  connectGoogle(): Promise<Settings>;
  disconnectGoogle(): Promise<Settings>;
  syncGoogle(): Promise<Settings>;
  getApiToken(): Promise<string>;
  regenerateApiToken(): Promise<string>;
  copyText(value: string): Promise<void>;
  listOutstanding(): Promise<PlannerEvent[]>;
  onChanged(listener: () => void): () => void;
  openPlanner(): Promise<void>;
}
export const API_PORT = 17379;
