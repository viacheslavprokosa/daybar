import AppKit
import SwiftUI
import DaybarCore

@main
struct DaybarApplication: App {
    @NSApplicationDelegateAdaptor(DaybarDelegate.self) private var delegate
    var body: some Scene { Settings { EmptyView() } }
}

@MainActor
final class DaybarDelegate: NSObject, NSApplicationDelegate {
    private var model: PlannerModel?
    private var statusItem: NSStatusItem?
    private var plannerWindow: NSWindow?
    private var reminderWindow: NSPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        do {
            let model = try PlannerModel()
            self.model = model
            model.notificationManager = NotificationManager(
                acknowledge: { [weak model] id in model?.acknowledge(id) },
                showReminder: { [weak self] in self?.showReminder() },
                updatePermission: { [weak model] status in model?.notificationStatus = status }
            )
            model.onRefresh = { [weak self] in self?.refreshMenu() }
            statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            statusItem?.button?.image = NSImage(systemSymbolName: "calendar.badge.clock", accessibilityDescription: "Daybar")
            statusItem?.button?.image?.isTemplate = true
            refreshMenu()
            model.start()
            model.notificationManager?.requestPermission()
        } catch {
            let alert = NSAlert(error: error); alert.runModal()
            NSApp.terminate(nil)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { model?.stop() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPlanner(); return true
    }
    private func refreshMenu() {
        let count = model?.outstanding.count ?? 0
        statusItem?.button?.title = count > 0 ? " \(count)" : ""
        let menu = NSMenu()
        let planner = NSMenuItem(title: "Відкрити Daybar", action: #selector(showPlanner), keyEquivalent: "")
        planner.target = self; menu.addItem(planner)
        let reminders = NSMenuItem(title: count > 0 ? "Нагадування (\(count))" : "Нагадування", action: #selector(openReminders), keyEquivalent: "")
        reminders.target = self; menu.addItem(reminders)
        let update = NSMenuItem(title: "Перевірити оновлення…", action: #selector(openUpdates), keyEquivalent: "")
        update.target = self; menu.addItem(update)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Вийти з Daybar", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self; menu.addItem(quit)
        statusItem?.menu = menu
        if count == 0 { reminderWindow?.orderOut(nil) }
    }
    @objc private func openReminders() {
        model?.page = .reminders
        showPlanner()
    }
    @objc private func openUpdates() {
        model?.page = .settings
        showPlanner()
        if let model { Task { await model.updates.check() } }
    }
    @objc private func quitApp() { NSApp.terminate(nil) }
    @objc private func showPlanner() {
        guard let model else { return }
        if plannerWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: PlannerView(model: model)))
            window.title = "Daybar"; window.styleMask = [.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView]
            window.setContentSize(NSSize(width:1120,height:740))
            window.minSize = NSSize(width:900,height:580)
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("DaybarPlanner")
            plannerWindow = window
        }
        model.reload(); NSApp.activate(ignoringOtherApps: true); plannerWindow?.makeKeyAndOrderFront(nil)
    }
    @objc private func showReminder() {
        guard let model, !model.outstanding.isEmpty else { return }
        if reminderWindow == nil {
            let panel = NSPanel(contentRect: NSRect(x:0,y:0,width:460,height:440),styleMask:[.titled,.closable,.resizable,.utilityWindow],backing:.buffered,defer:false)
            panel.title = "Daybar — нагадування"; panel.isFloatingPanel = true; panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false; panel.level = .floating
            panel.contentViewController = NSHostingController(rootView: ReminderPanel(model:model, openCalendar:{ [weak self] in self?.model?.page = .calendar; self?.showPlanner() }))
            panel.center(); reminderWindow = panel
        }
        NSApp.activate(ignoringOtherApps: true); reminderWindow?.makeKeyAndOrderFront(nil)
    }
}
