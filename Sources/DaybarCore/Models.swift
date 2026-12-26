import Foundation

public enum EventSource: String, Codable, Sendable { case local }
public enum EventStatus: String, Codable, Sendable { case pending, fired, acknowledged }
public enum WebhookType: String, Codable, Sendable {
    case created = "event.created", updated = "event.updated", fired = "event.fired", acknowledged = "event.acknowledged"
}
public struct PlannerEvent: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var source: EventSource
    public var title: String
    public var description: String
    public var notes: String
    public var startAt: Date
    public var endAt: Date
    public var allDay: Bool
    public var status: EventStatus = .pending
    public var firedAt: Date?
    public var acknowledgedAt: Date?
    public var lastAlertAt: Date?
    public var updatedAt: Date
    public init(id: String, source: EventSource, title: String, description: String = "", notes: String = "", startAt: Date, endAt: Date, allDay: Bool = false, updatedAt: Date = Date()) {
        self.id = id; self.source = source; self.title = title; self.description = description; self.notes = notes
        self.startAt = startAt; self.endAt = endAt; self.allDay = allDay; self.updatedAt = updatedAt
    }
}
public enum EventValidationIssue: String, CaseIterable, LocalizedError, Sendable {
    case titleRequired, titleTooLong, invalidDateRange, descriptionTooLong, notesTooLong
    public var errorDescription: String? {
        switch self {
        case .titleRequired: return "Введіть назву події."
        case .titleTooLong: return "Назва має містити не більше 500 символів."
        case .invalidDateRange: return "Кінець має бути пізніше за початок."
        case .descriptionTooLong: return "Опис має містити не більше 100 000 символів."
        case .notesTooLong: return "Примітки мають містити не більше 100 000 символів."
        }
    }
}
public struct EventInput: Equatable, Sendable {
    public var title: String
    public var description: String
    public var notes: String
    public var startAt: Date
    public var endAt: Date
    public var allDay: Bool
    public init(title: String = "", description: String = "", notes: String = "", startAt: Date, endAt: Date, allDay: Bool = false) {
        self.title = title; self.description = description; self.notes = notes; self.startAt = startAt; self.endAt = endAt; self.allDay = allDay
    }
    public init(event: PlannerEvent) { self.init(title: event.title, description: event.description, notes: event.notes, startAt: event.startAt, endAt: event.endAt, allDay: event.allDay) }
    private var normalized: EventInput {
        var result = self
        result.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        result.startAt = Date(timeIntervalSince1970: floor(startAt.timeIntervalSince1970))
        result.endAt = Date(timeIntervalSince1970: floor(endAt.timeIntervalSince1970))
        return result
    }
    public var validationIssues: [EventValidationIssue] {
        let value = normalized
        var issues: [EventValidationIssue] = []
        if value.title.isEmpty { issues.append(.titleRequired) }
        if value.title.count > 500 { issues.append(.titleTooLong) }
        if !value.startAt.timeIntervalSince1970.isFinite || !value.endAt.timeIntervalSince1970.isFinite || value.endAt <= value.startAt { issues.append(.invalidDateRange) }
        if value.description.count > 100_000 { issues.append(.descriptionTooLong) }
        if value.notes.count > 100_000 { issues.append(.notesTooLong) }
        return issues
    }
    public func validated() throws -> EventInput {
        if let issue = validationIssues.first { throw issue }
        return normalized
    }
    // The editor displays inclusive dates for all-day events; persistence uses an exclusive end.
    public func fromEditor(calendar: Calendar = .current) -> EventInput {
        guard allDay else { return self }
        var result = self
        result.startAt = calendar.startOfDay(for: startAt)
        let lastDay = calendar.startOfDay(for: endAt)
        result.endAt = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay
        return result
    }
    public static func forEditor(event: PlannerEvent, calendar: Calendar = .current) -> EventInput {
        var result = EventInput(event: event)
        if result.allDay { result.endAt = calendar.date(byAdding: .day, value: -1, to: event.endAt) ?? event.startAt }
        return result
    }
}
public struct DaybarSettings: Equatable, Sendable {
    public var webhookURL = ""
    public var webhookConfigured = false
    public var popupEnabled = true
    public var repeatMinutes = 3
    public var apiEnabled = false
    public var launchAtLogin = false
    public init() {}
}
public struct WebhookPayload: Codable, Sendable {
    public let version: Int
    public let deliveryId: String
    public let type: WebhookType
    public let occurredAt: Date
    public let event: PlannerEvent
}
public struct OutboxDelivery: Sendable {
    public let id: String
    public let url: String
    public let payload: Data
    public let attempts: Int
}
public struct DaybarError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
public enum Codec {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }
}
public func dayRange(_ date: Date, calendar: Calendar = .current) -> DateInterval {
    let start = calendar.startOfDay(for: date)
    return DateInterval(start: start, end: calendar.date(byAdding: .day, value: 1, to: start)!)
}
public func localDayString(_ date: Date, calendar: Calendar = .current) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}
