import AppKit
import DaybarCore
import Foundation
import UserNotifications

/// Native macOS notifications with an action and an in-app confirmation fallback.
@MainActor
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private let acknowledge: (String) -> Void
    private let showReminder: () -> Void
    private let updatePermission: (String) -> Void
    private var visibleIDs = Set<String>()
    private let category = "DAYBAR_EVENT"
    init(acknowledge: @escaping (String) -> Void, showReminder: @escaping () -> Void, updatePermission: @escaping (String) -> Void) {
        self.acknowledge = acknowledge; self.showReminder = showReminder; self.updatePermission = updatePermission
        super.init()
        center.delegate = self
        let action = UNNotificationAction(identifier: "ACKNOWLEDGE", title: "Побачив", options: [])
        center.setNotificationCategories([UNNotificationCategory(identifier: category, actions: [action], intentIdentifiers: [], options: [])])
    }
    func requestPermission() {
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshPermission() }
        }
    }
    func refreshPermission() {
        center.getNotificationSettings { [weak self] settings in
            let status: String
            switch settings.authorizationStatus {
            case .authorized, .provisional: status = "Дозволено"
            case .denied: status = "Заборонено в системних налаштуваннях"
            case .notDetermined: status = "Потрібен дозвіл"
            default: status = "Недоступно"
            }
            Task { @MainActor in self?.updatePermission(status) }
        }
    }
    func show(_ event: PlannerEvent, popup: Bool) {
        clear(event.id)
        visibleIDs.insert(event.id)
        if popup { showReminder() }
        center.getNotificationSettings { [weak self] settings in
            Task { @MainActor in
                guard let self, self.visibleIDs.contains(event.id) else { return }
                if settings.authorizationStatus == .denied || settings.authorizationStatus == .notDetermined {
                    NSSound.beep()
                    self.showReminder()
                    return
                }
                let content = UNMutableNotificationContent()
                content.title = event.title
                content.subtitle = "Daybar — час події"
                content.body = event.notes.isEmpty ? (event.description.isEmpty ? "Підтвердьте, що побачили нагадування." : event.description) : event.notes
                content.sound = .default
                content.categoryIdentifier = self.category
                content.userInfo = ["eventID": event.id]
                do {
                    try await self.center.add(UNNotificationRequest(identifier: event.id, content: content, trigger: nil))
                    // An acknowledgement may arrive while the async submission is in flight.
                    if !self.visibleIDs.contains(event.id) { self.clear(event.id) }
                } catch {
                    guard self.visibleIDs.contains(event.id) else { return }
                    NSSound.beep(); self.showReminder()
                }
            }
        }
    }
    func testNotification() async throws {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            throw DaybarError("Сповіщення не дозволені. Натисніть «Запросити дозвіл» або відкрийте System Settings → Notifications → Daybar.")
        }
        guard settings.alertSetting != .disabled else {
            throw DaybarError("Банери вимкнені. Увімкніть сповіщення Daybar у системних налаштуваннях.")
        }
        let content = UNMutableNotificationContent()
        content.title = "Daybar — тест"
        content.body = "Якщо ви це бачите, системні сповіщення працюють."
        content.sound = .default
        try await center.add(UNNotificationRequest(identifier: "test-"+UUID().uuidString, content:content, trigger:nil))
    }
    func clear(_ id: String) {
        visibleIDs.remove(id)
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }
    func reconcile(_ ids: Set<String>) { for id in visibleIDs.subtracting(ids) { clear(id) } }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let id = response.notification.request.content.userInfo["eventID"] as? String
        Task { @MainActor [weak self] in
            if action == "ACKNOWLEDGE", let id { self?.acknowledge(id) }
            else if action == UNNotificationDefaultActionIdentifier { self?.showReminder() }
            completionHandler()
        }
    }
}
