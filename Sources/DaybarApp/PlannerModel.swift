import AppKit
import Combine
import DaybarCore
import Foundation
import ServiceManagement

enum PlannerPage: String, CaseIterable {
    case calendar = "Календар", reminders = "Нагадування", settings = "Налаштування"
    var icon: String {
        switch self { case .calendar: return "calendar"; case .reminders: return "bell"; case .settings: return "gearshape" }
    }
}

@MainActor
final class PlannerModel: ObservableObject {
    @Published var page: PlannerPage = .calendar
    let updates = UpdateManager()
    @Published var day = Calendar.current.startOfDay(for: Date())
    @Published var events: [PlannerEvent] = []
    @Published var outstanding: [PlannerEvent] = []
    @Published var selectedID: String?
    @Published var settings = DaybarSettings()
    @Published var apiStatus = "Вимкнено"
    @Published var errorMessage: String?
    @Published var notificationStatus = "Не перевірено"
    let store: Storage
    private let vault: KeychainVault
    private let scheduler: DaybarCore.Scheduler
    private let webhooks: WebhookService
    private let readAPI: ReadAPI
    var notificationManager: NotificationManager?
    var onRefresh: (() -> Void)?
    private var timers: [Timer] = []
    private var wakeObserver: NSObjectProtocol?

    init() throws {
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Daybar", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let store = try Storage(path: directory.appendingPathComponent("daybar-native.sqlite").path)
        let vault = KeychainVault()
        self.store = store
        self.vault = vault
        scheduler = DaybarCore.Scheduler(store: store)
        webhooks = WebhookService(store: store, secrets: vault)
        readAPI = ReadAPI(store: store, secrets: vault)
        reload()
    }
    var selected: PlannerEvent? { events.first { $0.id == selectedID } }
    func reload() {
        do {
            settings = try store.settings()
            events = try store.list(dayRange(day))
            outstanding = try store.outstanding()
            if let selectedID, !events.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
            notificationManager?.reconcile(Set(outstanding.map(\.id)))
            apiStatus = readAPI.status
            onRefresh?()
        } catch { report(error) }
    }
    func report(_ error: Error) { errorMessage = error.localizedDescription }
    func selectDay(_ date: Date) {
        day = Calendar.current.startOfDay(for: date); selectedID = nil; reload()
    }
    func stepDay(_ value: Int) { if let next = Calendar.current.date(byAdding: .day, value: value, to: day) { selectDay(next) } }
    func select(_ event: PlannerEvent) { if !dayRange(day).contains(event.startAt) { selectDay(event.startAt) }; selectedID = event.id }
    func save(_ input: EventInput, id: String?) throws {
        // Form errors belong to the sheet, not the underlying window's alert.
        let event = try store.saveLocal(input, id: id)
        selectDay(event.startAt); selectedID = event.id; tick()
        Task { await webhooks.flush() }
    }
    @discardableResult
    func saveNotes(id: String, text: String) -> Bool {
        do { try store.saveNotes(id: id, notes: text); reload(); Task { await webhooks.flush() }; return true }
        catch { report(error); return false }
    }
    func delete(_ event: PlannerEvent) {
        do { try store.deleteLocal(id: event.id); notificationManager?.clear(event.id); reload() }
        catch { report(error) }
    }
    func acknowledge(_ id: String) {
        do { try store.acknowledge(id: id); notificationManager?.clear(id); reload(); Task { await webhooks.flush() } }
        catch { report(error) }
    }
    func tick() {
        do {
            let fired = try scheduler.tick(repeatMinutes: settings.repeatMinutes)
            reload()
            for event in fired { notificationManager?.show(event, popup: settings.popupEnabled) }
            if !fired.isEmpty { Task { await webhooks.flush() } }
        } catch { report(error) }
    }
    func start() {
        guard timers.isEmpty else { return }
        let schedulerTimer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        let webhookTimer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in Task { @MainActor in await self?.webhooks.flush() } }
        for timer in [schedulerTimer, webhookTimer] { RunLoop.main.add(timer, forMode: .common); timers.append(timer) }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        Task {
            do { try await readAPI.configure(enabled: settings.apiEnabled) }
            catch { report(error) }
            reload(); tick(); await webhooks.flush()
        }
    }
    func stop() {
        timers.forEach { $0.invalidate() }; timers.removeAll()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        readAPI.stop()
    }
    func saveSettings(webhookURL: String, secret: String, popup: Bool, repeats: Int, apiEnabled: Bool, launchAtLogin: Bool) async -> Bool {
        let trimmedURL = webhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if !trimmedURL.isEmpty {
                guard let url = URLComponents(string: trimmedURL), url.scheme?.lowercased() == "https",
                      url.host != nil, url.user == nil, url.password == nil, url.fragment == nil else {
                    throw DaybarError("Вкажіть захищений HTTPS URL без логіна, пароля або фрагмента.")
                }
                if !secret.isEmpty && secret.count < 16 { throw DaybarError("Ключ вебхука має містити щонайменше 16 символів.") }
                if secret.isEmpty && !settings.webhookConfigured { throw DaybarError("Введіть секретний ключ вебхука.") }
            }
            if !secret.isEmpty && secret.count < 16 { throw DaybarError("Ключ вебхука має містити щонайменше 16 символів.") }
            let changed = trimmedURL != settings.webhookURL || !secret.isEmpty
            if !secret.isEmpty { try vault.set("webhook", secret); try store.set("webhookConfigured", "true") }
            if changed { try webhooks.settingsChanged() }
            try store.set("webhookURL", trimmedURL)
            try store.set("popupEnabled", String(popup))
            try store.set("repeatMinutes", String(max(1, min(60, repeats))))
            try store.set("apiEnabled", String(apiEnabled))
            if launchAtLogin != settings.launchAtLogin {
                if launchAtLogin { try SMAppService.mainApp.register() }
                else { try await SMAppService.mainApp.unregister() }
                try store.set("launchAtLogin", String(launchAtLogin))
            }
            try await readAPI.configure(enabled: apiEnabled)
            reload(); return true
        } catch { reload(); report(error); return false }
    }
    func copyAPIToken(rotate: Bool = false) -> Bool {
        do {
            let token: String
            if rotate { token = try readAPI.rotateToken() } else { token = try readAPI.getToken() }
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(token, forType: .string); return true
        } catch { report(error); return false }
    }
}
