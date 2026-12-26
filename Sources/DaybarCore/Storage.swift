import Foundation
import CSQLite

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
private enum SQL {
    case text(String), number(Double), integer(Int), blob(Data), null
    var string: String? { if case let .text(value) = self { return value }; return nil }
    var data: Data? { if case let .blob(value) = self { return value }; return nil }
    var int: Int? { if case let .integer(value) = self { return value }; return nil }
}

public final class Storage {
    private var db: OpaquePointer?
    public init(path: String) throws {
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let error = failure(); if let db { sqlite3_close(db) }; db = nil; throw error
        }
        try execute("""
        PRAGMA journal_mode=WAL;
        PRAGMA busy_timeout=5000;
        CREATE TABLE IF NOT EXISTS events (
          id TEXT PRIMARY KEY, source TEXT NOT NULL, payload BLOB NOT NULL,
          start_at REAL NOT NULL, end_at REAL NOT NULL, all_day INTEGER NOT NULL,
          status TEXT NOT NULL, last_alert_at REAL, active INTEGER NOT NULL DEFAULT 1
        );
        CREATE INDEX IF NOT EXISTS idx_event_range ON events(active,start_at,end_at);
        CREATE INDEX IF NOT EXISTS idx_event_due ON events(active,status,start_at);
        CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY,value TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS outbox(id TEXT PRIMARY KEY,url TEXT NOT NULL,payload BLOB NOT NULL,attempts INTEGER NOT NULL DEFAULT 0,next_attempt_at REAL NOT NULL,delivered_at REAL,dead INTEGER NOT NULL DEFAULT 0,last_error TEXT);
        CREATE INDEX IF NOT EXISTS idx_outbox_due ON outbox(dead,delivered_at,next_attempt_at);
        PRAGMA user_version=1;
        """)
    }
    deinit { if let db { sqlite3_close(db) } }
    private func failure() -> DaybarError {
        if let db, let message = sqlite3_errmsg(db) { return DaybarError(String(cString: message)) }; return DaybarError("SQLite error")
    }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }
    private func query(_ sql: String, _ parameters: [SQL] = []) throws -> [[String: SQL]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw failure() }
        defer { sqlite3_finalize(stmt) }
        for (index, parameter) in parameters.enumerated() {
            let i = Int32(index + 1), code: Int32
            switch parameter {
            case let .text(value): code = value.withCString { sqlite3_bind_text(stmt, i, $0, -1, transient) }
            case let .number(value): code = sqlite3_bind_double(stmt, i, value)
            case let .integer(value): code = sqlite3_bind_int64(stmt, i, Int64(value))
            case let .blob(value):
                code = value.withUnsafeBytes { sqlite3_bind_blob(stmt, i, $0.baseAddress, Int32($0.count), transient) }
            case .null: code = sqlite3_bind_null(stmt, i)
            }
            guard code == SQLITE_OK else { throw failure() }
        }
        var rows: [[String: SQL]] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { return rows }
            guard code == SQLITE_ROW else { throw failure() }
            var row: [String: SQL] = [:]
            for i in 0..<sqlite3_column_count(stmt) {
                let key = String(cString: sqlite3_column_name(stmt, i))
                switch sqlite3_column_type(stmt, i) {
                case SQLITE_TEXT: row[key] = .text(String(cString: sqlite3_column_text(stmt, i)))
                case SQLITE_INTEGER: row[key] = .integer(Int(sqlite3_column_int64(stmt, i)))
                case SQLITE_FLOAT: row[key] = .number(sqlite3_column_double(stmt, i))
                case SQLITE_BLOB:
                    let count = Int(sqlite3_column_bytes(stmt, i))
                    row[key] = .blob(count == 0 ? Data() : Data(bytes: sqlite3_column_blob(stmt, i)!, count: count))
                default: row[key] = .null
                }
            }
            rows.append(row)
        }
    }
    private func transaction<T>(_ block: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do { let value = try block(); try execute("COMMIT"); return value }
        catch { try? execute("ROLLBACK"); throw error }
    }
    private func time(_ date: Date) -> SQL { .number(date.timeIntervalSince1970) }
    private func event(_ row: [String: SQL]) throws -> PlannerEvent {
        guard let data = row["payload"]?.data else { throw DaybarError("Event data missing") }
        return try Codec.decode(PlannerEvent.self, from: data)
    }
    public func setting(_ key: String) throws -> String? { try query("SELECT value FROM settings WHERE key=?", [.text(key)]).first?["value"]?.string }
    public func set(_ key: String, _ value: String?) throws {
        if let value { _ = try query("INSERT INTO settings (key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [.text(key), .text(value)]) }
        else { _ = try query("DELETE FROM settings WHERE key=?", [.text(key)]) }
    }
    public func settings() throws -> DaybarSettings {
        var value = DaybarSettings()
        value.webhookURL = try setting("webhookURL") ?? ""
        value.webhookConfigured = try setting("webhookConfigured") == "true"
        value.popupEnabled = try setting("popupEnabled") != "false"
        value.repeatMinutes = max(1, min(60, Int(try setting("repeatMinutes") ?? "") ?? 3))
        value.apiEnabled = try setting("apiEnabled") == "true"
        value.launchAtLogin = try setting("launchAtLogin") == "true"
        return value
    }
    public func get(_ id: String) throws -> PlannerEvent? {
        try query("SELECT payload FROM events WHERE id=? AND active=1", [.text(id)]).first.map(event)
    }
    public func list(_ range: DateInterval) throws -> [PlannerEvent] {
        try query("SELECT payload FROM events WHERE active=1 AND start_at<? AND end_at>? ORDER BY all_day DESC,start_at", [time(range.end), time(range.start)]).map(event)
    }
    public func outstanding() throws -> [PlannerEvent] {
        try query("SELECT payload FROM events WHERE active=1 AND status='fired' ORDER BY start_at").map(event)
    }
    private func persist(_ event: PlannerEvent) throws {
        _ = try query("""
        INSERT INTO events(id,source,payload,start_at,end_at,all_day,status,last_alert_at,active)
        VALUES(?,?,?,?,?,?,?,?,1)
        ON CONFLICT(id) DO UPDATE SET payload=excluded.payload,start_at=excluded.start_at,end_at=excluded.end_at,
          all_day=excluded.all_day,status=excluded.status,last_alert_at=excluded.last_alert_at,active=1
        """, [.text(event.id), .text(event.source.rawValue), .blob(try Codec.encode(event)), time(event.startAt), time(event.endAt),
              .integer(event.allDay ? 1 : 0), .text(event.status.rawValue), event.lastAlertAt.map(time) ?? .null])
    }
    private func enqueue(_ type: WebhookType, _ event: PlannerEvent, _ now: Date) throws {
        guard let url = try setting("webhookURL"), !url.isEmpty, try setting("webhookConfigured") == "true" else { return }
        let id = UUID().uuidString
        let payload = WebhookPayload(version: 1, deliveryId: id, type: type, occurredAt: now, event: event)
        _ = try query("INSERT INTO outbox(id,url,payload,next_attempt_at) VALUES(?,?,?,?)", [.text(id), .text(url), .blob(try Codec.encode(payload)), time(now)])
    }
    private func reset(_ event: inout PlannerEvent) { event.status = .pending; event.firedAt = nil; event.lastAlertAt = nil; event.acknowledgedAt = nil }
    @discardableResult public func saveLocal(_ raw: EventInput, id: String? = nil, now: Date = Date()) throws -> PlannerEvent {
        let input = try raw.validated()
        return try transaction {
            if let id {
                guard var current = try get(id), current.source == .local else { throw DaybarError("Лише локальні події можна змінювати.") }
                guard EventInput(event: current) != input else { return current }
                let resetNeeded = current.startAt != input.startAt || current.allDay != input.allDay
                current.title = input.title; current.description = input.description; current.notes = input.notes
                current.startAt = input.startAt; current.endAt = input.endAt; current.allDay = input.allDay; current.updatedAt = now
                if resetNeeded { reset(&current) }
                try persist(current); try enqueue(.updated, current, now); return current
            }
            let event = PlannerEvent(id: UUID().uuidString, source: .local, title: input.title, description: input.description, notes: input.notes, startAt: input.startAt, endAt: input.endAt, allDay: input.allDay, updatedAt: now)
            try persist(event); try enqueue(.created, event, now); return event
        }
    }
    @discardableResult public func saveNotes(id: String, notes: String, now: Date = Date()) throws -> PlannerEvent {
        guard notes.count <= 100_000 else { throw DaybarError("Примітка занадто довга") }
        return try transaction {
            guard var value = try get(id) else { throw DaybarError("Подію не знайдено") }
            guard value.notes != notes else { return value }
            value.notes = notes; value.updatedAt = now
            try persist(value); try enqueue(.updated, value, now); return value
        }
    }
    public func deleteLocal(id: String) throws {
        guard try get(id)?.source == .local else { throw DaybarError("Подію не знайдено") }
        _ = try query("UPDATE events SET active=0 WHERE id=?", [.text(id)])
    }
    public func due(now: Date, repeatMinutes: Int) throws -> [PlannerEvent] {
        try query("""
        SELECT payload FROM events WHERE active=1 AND all_day=0 AND
        ((status='pending' AND start_at<=? AND start_at>=?) OR (status='fired' AND (last_alert_at IS NULL OR last_alert_at<=?))) ORDER BY start_at
        """, [time(now), time(now.addingTimeInterval(-86_400)), time(now.addingTimeInterval(-Double(repeatMinutes)*60))]).map(event)
    }
    public func markAlert(id: String, now: Date) throws -> PlannerEvent? {
        try transaction {
            guard var value = try get(id), !value.allDay, value.startAt <= now, value.status != .acknowledged else { return nil }
            let first = value.status == .pending
            value.status = .fired; value.firedAt = value.firedAt ?? now; value.lastAlertAt = now; value.updatedAt = now
            try persist(value); if first { try enqueue(.fired, value, now) }; return value
        }
    }
    @discardableResult public func acknowledge(id: String, now: Date = Date()) throws -> PlannerEvent {
        try transaction {
            guard var value = try get(id) else { throw DaybarError("Подію не знайдено") }
            if value.status == .acknowledged { return value }
            guard value.status == .fired else { throw DaybarError("Подія ще не спрацювала") }
            value.status = .acknowledged; value.acknowledgedAt = now; value.updatedAt = now
            try persist(value); try enqueue(.acknowledged, value, now); return value
        }
    }
    public func deliveries(now: Date = Date()) throws -> [OutboxDelivery] {
        try query("SELECT id,url,payload,attempts FROM outbox WHERE delivered_at IS NULL AND dead=0 AND next_attempt_at<=? ORDER BY next_attempt_at,id LIMIT 20", [time(now)]).compactMap { row in
            guard let id = row["id"]?.string, let url = row["url"]?.string, let payload = row["payload"]?.data, let attempts = row["attempts"]?.int else { return nil }
            return OutboxDelivery(id: id,url: url,payload: payload,attempts: attempts)
        }
    }
    public func delivered(_ id: String, now: Date = Date()) throws {
        _ = try query("UPDATE outbox SET delivered_at=? WHERE id=?", [time(now),.text(id)])
    }
    public func deliveryFailed(_ id: String, attempts: Int, next: Date, error: String, dead: Bool) throws {
        _ = try query("UPDATE outbox SET attempts=?,next_attempt_at=?,last_error=?,dead=? WHERE id=?", [.integer(attempts),time(next),.text(String(error.prefix(500))),.integer(dead ? 1 : 0),.text(id)])
    }
    public func cancelDeliveries() throws {
        _ = try query("UPDATE outbox SET dead=1,last_error='Webhook settings changed' WHERE delivered_at IS NULL AND dead=0")
    }
}
