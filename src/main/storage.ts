import { DatabaseSync } from 'node:sqlite';
import { randomUUID } from 'node:crypto';
import type { EventInput, ImportedEvent, PlannerEvent, WebhookType } from '../shared/model';

interface OutboxRow { id: string; payload: string; url: string; attempts: number; next_attempt_at: string }
type Row = Record<string, unknown>;
function map(row: Row): PlannerEvent {
  return {
    id: String(row.id), source: row.source as PlannerEvent['source'],
    title: String(row.title), description: String(row.description), notes: String(row.notes),
    startAt: String(row.start_at), endAt: String(row.end_at), allDay: Boolean(row.all_day),
    status: row.status as PlannerEvent['status'], firedAt: row.fired_at as string | null,
    acknowledgedAt: row.acknowledged_at as string | null, lastAlertAt: row.last_alert_at as string | null,
    updatedAt: String(row.updated_at),
  };
}
export class Storage {
  private db: DatabaseSync;
  constructor(path: string) {
    this.db = new DatabaseSync(path);
    this.db.exec(`PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON;
      CREATE TABLE IF NOT EXISTS events (
        id TEXT PRIMARY KEY, source TEXT NOT NULL CHECK(source IN ('local','google')),
        title TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', notes TEXT NOT NULL DEFAULT '',
        start_at TEXT NOT NULL, end_at TEXT NOT NULL, all_day INTEGER NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','fired','acknowledged')),
        fired_at TEXT, acknowledged_at TEXT, last_alert_at TEXT, updated_at TEXT NOT NULL,
        active INTEGER NOT NULL DEFAULT 1
      ) STRICT;
      CREATE INDEX IF NOT EXISTS events_range ON events(active,start_at,end_at);
      CREATE INDEX IF NOT EXISTS events_due ON events(active,status,start_at);
      CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL) STRICT;
      CREATE TABLE IF NOT EXISTS outbox (
        id TEXT PRIMARY KEY, payload TEXT NOT NULL, url TEXT NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0, next_attempt_at TEXT NOT NULL,
        delivered_at TEXT, dead INTEGER NOT NULL DEFAULT 0, last_error TEXT
      ) STRICT;
      CREATE INDEX IF NOT EXISTS outbox_due ON outbox(dead,delivered_at,next_attempt_at);`);
  }

  close(): void { this.db.close(); }
  private transaction<T>(fn: () => T): T {
    this.db.exec('BEGIN IMMEDIATE');
    try { const result = fn(); this.db.exec('COMMIT'); return result; }
    catch (error) { this.db.exec('ROLLBACK'); throw error; }
  }
  setting(key: string): string | null {
    const row = this.db.prepare('SELECT value FROM settings WHERE key=?').get(key);
    return row ? String(row.value) : null;
  }
  setSetting(key: string, value: string): void {
    this.db.prepare('INSERT INTO settings (key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value').run(key, value);
  }
  removeSetting(key: string): void { this.db.prepare('DELETE FROM settings WHERE key=?').run(key); }
  get(id: string): PlannerEvent | undefined {
    const row = this.db.prepare('SELECT * FROM events WHERE id=? AND active=1').get(id);
    return row ? map(row) : undefined;
  }
  private require(id: string): PlannerEvent {
    const event = this.get(id);
    if (!event) throw new Error('Event not found');
    return event;
  }
  list(start: string, end: string): PlannerEvent[] {
    return this.db.prepare('SELECT * FROM events WHERE active=1 AND start_at < ? AND end_at > ? ORDER BY all_day DESC,start_at,title').all(end, start).map(map);
  }
  outstanding(): PlannerEvent[] {
    return this.db.prepare("SELECT * FROM events WHERE active=1 AND status='fired' ORDER BY start_at").all().map(map);
  }
  private enqueue(type: WebhookType, event: PlannerEvent, now: string): void {
    const url = this.setting('webhookUrl');
    if (!url || !this.setting('secret.webhook')) return;
    const id = randomUUID();
    const payload = JSON.stringify({ version: 1, deliveryId: id, type, occurredAt: now, event });
    this.db.prepare('INSERT INTO outbox (id,payload,url,next_attempt_at) VALUES (?,?,?,?)').run(id, payload, url, now);
  }
  saveLocal(input: EventInput, id?: string, now = new Date().toISOString()): PlannerEvent {
    return this.transaction(() => {
      if (!id) {
        id = randomUUID();
        this.db.prepare("INSERT INTO events (id,source,title,description,notes,start_at,end_at,all_day,updated_at) VALUES (?,'local',?,?,?,?,?,?,?)")
          .run(id, input.title, input.description, input.notes, input.startAt, input.endAt, Number(input.allDay), now);
        const event = this.require(id); this.enqueue('event.created', event, now); return event;
      }
      const previous = this.require(id);
      if (previous.source !== 'local') throw new Error('Google event is read-only except notes');
      if (previous.title===input.title && previous.description===input.description && previous.notes===input.notes && previous.startAt===input.startAt && previous.endAt===input.endAt && previous.allDay===input.allDay) return previous;
      const changed = previous.startAt !== input.startAt || previous.allDay !== input.allDay;
      this.db.prepare(`UPDATE events SET title=?,description=?,notes=?,start_at=?,end_at=?,all_day=?,updated_at=?,
        status=CASE WHEN ? THEN 'pending' ELSE status END,
        fired_at=CASE WHEN ? THEN NULL ELSE fired_at END, acknowledged_at=CASE WHEN ? THEN NULL ELSE acknowledged_at END,
        last_alert_at=CASE WHEN ? THEN NULL ELSE last_alert_at END WHERE id=?`)
        .run(input.title,input.description,input.notes,input.startAt,input.endAt,Number(input.allDay),now,Number(changed),Number(changed),Number(changed),Number(changed),id);
      const event = this.require(id); this.enqueue('event.updated', event, now); return event;
    });
  }
  saveNotes(id: string, notes: string, now = new Date().toISOString()): PlannerEvent {
    return this.transaction(() => {
      const previous = this.require(id);
      if (previous.notes === notes) return previous;
      this.db.prepare('UPDATE events SET notes=?,updated_at=? WHERE id=?').run(notes,now,id);
      const event = this.require(id); this.enqueue('event.updated',event,now); return event;
    });
  }
  deleteLocal(id: string): void {
    const event = this.require(id);
    if (event.source !== 'local') throw new Error('Delete Google events in Google Calendar');
    this.db.prepare('UPDATE events SET active=0 WHERE id=?').run(id);
  }
  /** Complete snapshot only: preserve rows/notes outside the queried time range. */
  importGoogle(items: ImportedEvent[], start: string, end: string, now = new Date().toISOString()): number {
    return this.transaction(() => {
      const ids = new Set<string>();
      let changed = 0;
      for (const item of items) {
        const id = 'google:'+item.id; ids.add(id);
        const row = this.db.prepare('SELECT * FROM events WHERE id=?').get(id);
        if (!row) {
          this.db.prepare("INSERT INTO events (id,source,title,description,start_at,end_at,all_day,updated_at) VALUES (?,'google',?,?,?,?,?,?)")
            .run(id,item.title,item.description,item.startAt,item.endAt,Number(item.allDay),now);
          this.enqueue('event.created',this.require(id),now); changed++; continue;
        }
        const previous = map(row);
        if (row.active && previous.title===item.title && previous.description===item.description &&
          previous.startAt===item.startAt && previous.endAt===item.endAt && previous.allDay===item.allDay) continue;
        const reset = previous.startAt!==item.startAt || previous.allDay!==item.allDay;
        this.db.prepare(`UPDATE events SET active=1,title=?,description=?,start_at=?,end_at=?,all_day=?,updated_at=?,
          status=CASE WHEN ? THEN 'pending' ELSE status END,
          fired_at=CASE WHEN ? THEN NULL ELSE fired_at END, acknowledged_at=CASE WHEN ? THEN NULL ELSE acknowledged_at END,
          last_alert_at=CASE WHEN ? THEN NULL ELSE last_alert_at END WHERE id=?`)
          .run(item.title,item.description,item.startAt,item.endAt,Number(item.allDay),now,Number(reset),Number(reset),Number(reset),Number(reset),id);
        this.enqueue('event.updated',this.require(id),now); changed++;
      }
      const cached = this.db.prepare("SELECT id FROM events WHERE source='google' AND active=1 AND start_at < ? AND end_at > ?").all(end,start);
      for (const row of cached) {
        const id=String(row.id);
        if (!ids.has(id)) { this.db.prepare('UPDATE events SET active=0 WHERE id=?').run(id); changed++; }
      }
      return changed;
    });
  }
  due(now: string, catchupStart: string, repeatBefore: string): PlannerEvent[] {
    return this.db.prepare(`SELECT * FROM events WHERE active=1 AND all_day=0 AND
      ((status='pending' AND start_at<=? AND start_at>=?) OR
       (status='fired' AND (last_alert_at IS NULL OR last_alert_at<=?)))
      ORDER BY start_at`).all(now,catchupStart,repeatBefore).map(map);
  }
  markAlert(id: string, now: string): PlannerEvent | undefined {
    return this.transaction(() => {
      const event=this.get(id);
      if (!event || event.status==='acknowledged' || event.allDay || event.startAt>now) return undefined;
      this.db.prepare("UPDATE events SET status='fired',fired_at=COALESCE(fired_at,?),last_alert_at=?,updated_at=? WHERE id=?").run(now,now,now,id);
      const result=this.require(id);
      if (event.status==='pending') this.enqueue('event.fired',result,now);
      return result;
    });
  }
  acknowledge(id: string, now = new Date().toISOString()): PlannerEvent {
    return this.transaction(() => {
      const previous=this.require(id);
      if (previous.status==='acknowledged') return previous;
      if (previous.status!=='fired') throw new Error('Event has not fired');
      this.db.prepare("UPDATE events SET status='acknowledged',acknowledged_at=?,updated_at=? WHERE id=?").run(now,now,id);
      const event=this.require(id); this.enqueue('event.acknowledged',event,now); return event;
    });
  }
  pendingDeliveries(now: string, limit=20): OutboxRow[] {
    return this.db.prepare('SELECT id,payload,url,attempts,next_attempt_at FROM outbox WHERE delivered_at IS NULL AND dead=0 AND next_attempt_at<=? ORDER BY next_attempt_at LIMIT ?').all(now,limit) as unknown as OutboxRow[];
  }
  delivered(id: string, now: string): void { this.db.prepare('UPDATE outbox SET delivered_at=? WHERE id=?').run(now,id); }
  failed(id: string, attempts: number, next: string, error: string, dead: boolean): void {
    this.db.prepare('UPDATE outbox SET attempts=?,next_attempt_at=?,last_error=?,dead=? WHERE id=?').run(attempts,next,error.slice(0,500),Number(dead),id);
  }
  cancelDeliveries(): void { this.db.prepare("UPDATE outbox SET dead=1,last_error='Webhook settings changed' WHERE delivered_at IS NULL AND dead=0").run(); }
}
