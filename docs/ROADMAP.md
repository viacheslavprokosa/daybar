# Roadmap

The project now uses native Swift and SwiftUI, with no Electron or Google Calendar integration. Next: macOS native UI acceptance, notification permission diagnostics, backup/export, optional recurrence and schema migrations, distribution signing.

For iPhone/iPad create an iOS SwiftUI target that shares portable event model, scheduler semantics and storage contract. AppKit / menu bar stays in macOS app only. iOS does not guarantee one-minute background timers; use scheduled UserNotifications and action categories, refresh on launch and system-granted background opportunities. Notes and ack states remain local unless the owner explicitly requests cross-device sync; plan versioned authenticated HTTPS or optional iCloud only with consent.
