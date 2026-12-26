# Roadmap

The current Electron application is explicitly desktop-only. iPhone/iPad support will be a separate client, not an Electron build.

## v0.1 — desktop MVP
- Google read-only primary calendar with offline SQLite cache
- Scheduler + native alerts + acknowledgement
- Local notes, local events, day grid
- Outbox HMAC webhooks, local authenticated read API
- Reproducible arm64 build and documentation

## v0.2 — macOS hardening
- Native integration smoke testing; stable Developer ID signing/notarization; verify macOS notification actions.
- Schema versioning/migrations, backup/export/import, diagnostics for missed notifications and dead-letter webhooks.
- Google multi-calendar selection, incremental sync with syncToken, account identity and authorization expiry handling.
- Configurable reminder schedules, all-day reminders only if user opts in; accessibility improvements.
- Add native UI automated integration tests and CI release packaging. Consider reducing Electron memory usage further based on actual profiling.

## v0.3 — device-independent data layer

Before creating mobile apps, agree on a canonical remote contract. A small backend (Go or TypeScript) could sync local notes and ack status. Webhooks are a starting point for outbound events, not a full synchronization protocol. Use authenticated HTTPS + explicit user authorization, idempotency, revision/versioning, tombstones, conflict detection, retention/deletion policy. Never expose the localhost read API directly.

Potential monorepo after user approves:
```
apps/
  desktop/      current Electron app
  mobile/       SwiftUI or React Native/Expo
packages/
  contracts/    event DTOs, JSON schema/OpenAPI, portable tests
services/
  sync/         optional Go backend
```

Keep server/mobile contracts language-neutral so Swift can use generated Codable models or React Native can reuse TypeScript types. Keep scheduling semantics and ack lifecycle consistent across clients.

## v0.4 — iPhone/iPad

Recommended Apple-native approach: SwiftUI with adaptive iPhone/iPad layouts, UserNotifications with actions, Keychain, SQLite/SwiftData, background fetch within iOS constraints. React Native is an alternative if sharing TS code/UI logic matters. Mobile Google OAuth must use its appropriate client type/approved redirect method; desktop loopback OAuth is not portable to iOS.

iOS does **not** guarantee arbitrary one-minute background timers. Schedule local notifications ahead with UNUserNotificationCenter and action categories; refresh calendar on launch and system-granted background opportunities. Plan server push notification (APNs) if remote updates and cross-device acknowledgements are required. Respect platform notification limits and user privacy. ACK should persist immediately, clear local pending notifications and sync to other devices when online. Test offline/restart/conflict cases before release.

## Product decisions for owner

- Is only Google Calendar primary required, or multiple calendars / iCloud?
- Should local event create/edit later sync back to Google?
- Are notes and ack states private to a single device or shared?
- Native SwiftUI versus React Native; Android later?
- Hosting/provider, auth, data residency and retention; public repository license.
