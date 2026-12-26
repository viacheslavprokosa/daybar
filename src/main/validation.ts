import type { EventInput, SettingsPatch } from '../shared/model';
import { normalizeDate } from '../shared/dates';

function str(value: unknown, max: number, label: string): string {
  if (typeof value !== 'string' || value.length > max) throw new Error(`Invalid ${label}`);
  return value;
}
function bool(value: unknown, label: string): boolean {
  if (typeof value !== 'boolean') throw new Error(`Invalid ${label}`);
  return value;
}
function object(value: unknown): Record<string, unknown> {
  if (value === null || typeof value !== 'object' || Array.isArray(value)) throw new Error('Invalid input');
  return value as Record<string, unknown>;
}
export function eventId(value: unknown): string { return str(value, 512, 'event ID'); }
export function notes(value: unknown): string { return str(value, 100000, 'notes'); }
export function eventInput(value: unknown): EventInput {
  const v = object(value);
  const title = str(v.title, 500, 'title').trim();
  if (!title) throw new Error('Title required');
  const startAt = normalizeDate(str(v.startAt, 64, 'start'));
  const endAt = normalizeDate(str(v.endAt, 64, 'end'));
  if (endAt <= startAt) throw new Error('End must be after start');
  return { title, description: str(v.description, 100000, 'description'), notes: notes(v.notes), startAt, endAt, allDay: bool(v.allDay, 'allDay') };
}
export function settingsPatch(value: unknown): SettingsPatch {
  const v = object(value);
  const result: SettingsPatch = {};
  if (v.googleClientId !== undefined) result.googleClientId = str(v.googleClientId, 512, 'client ID').trim();
  if (v.googleClientSecret !== undefined) result.googleClientSecret = str(v.googleClientSecret, 1024, 'client secret').trim();
  if (v.webhookUrl !== undefined) {
    const url = str(v.webhookUrl, 2048, 'webhook URL').trim();
    if (url) {
      const parsed = new URL(url);
      if (parsed.protocol !== 'https:' || parsed.username || parsed.password || parsed.hash) throw new Error('Webhook requires an HTTPS URL without embedded credentials or fragment');
      result.webhookUrl = parsed.toString();
    } else result.webhookUrl = '';
  }
  if (v.webhookSecret !== undefined) {
    const secret = str(v.webhookSecret, 1024, 'webhook secret');
    if (secret && secret.length < 16) throw new Error('Webhook secret must have at least 16 characters');
    result.webhookSecret = secret;
  }
  for (const key of ['popupEnabled', 'apiEnabled', 'launchAtLogin'] as const) {
    if (v[key] !== undefined) result[key] = bool(v[key], key);
  }
  if (v.repeatMinutes !== undefined) {
    if (typeof v.repeatMinutes !== 'number' || !Number.isInteger(v.repeatMinutes) || v.repeatMinutes < 1 || v.repeatMinutes > 60) throw new Error('Repeat interval must be 1–60 minutes');
    result.repeatMinutes = v.repeatMinutes;
  }
  return result;
}
