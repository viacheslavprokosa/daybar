import type { DayRange } from './model';

export function localDay(date = new Date()): string {
  const pad = (v: number) => String(v).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth()+1)}-${pad(date.getDate())}`;
}

export function dayRange(day: string): DayRange {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(day)) throw new Error('Invalid day');
  const start = new Date(`${day}T00:00:00`);
  if (!Number.isFinite(start.getTime()) || localDay(start) !== day) throw new Error('Invalid day');
  const end = new Date(start);
  end.setDate(end.getDate() + 1);
  return { day, start: start.toISOString(), end: end.toISOString() };
}

export function shiftDay(day: string, amount: number): string {
  const date = new Date(dayRange(day).start);
  date.setDate(date.getDate() + amount);
  return localDay(date);
}

export function normalizeDate(value: string): string {
  const date = new Date(value);
  if (!Number.isFinite(date.getTime())) throw new Error('Invalid date');
  return date.toISOString();
}
