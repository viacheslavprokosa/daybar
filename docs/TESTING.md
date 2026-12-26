# Testing and acceptance

## Automated tests

`npm ci && npm test` with Node 24+. `npm run typecheck` checks the same strict TypeScript configuration without emitting files. The test suite uses Node's built-in test runner and in-memory/file-backed SQLite; Google network/token responses are mocked. Test runs do not touch your real Google account, Keychain, or notification settings.

Coverage:
- local day boundaries, input validation;
- local event / note CRUD state and immutable outbox;
- idempotent Google snapshot import, note & ack persistence, reschedule and cancellation;
- scheduler due, catch-up, repeat, acknowledged, all-day cases;
- HMAC byte-level signature, successful delivery, retry persistence;
- local API auth and day selection;
- Google PKCE, invalid state rejection and paginated calendar import with fake HTTP responses;
- persisted status/queue across SQLite restart.

## macOS arm64 manual checklist

This must run on a Mac; Linux unit test results are not a substitute for macOS native verification.

1. `uname -m` and `node -p process.arch` are arm64; run `npm ci`, `npm test`, `npm run dev`.
2. Tray/menu-bar icon appears, launch doesn't open main window, click menu → open. Close hides window; scheduler remains alive. Reopen, inspect light/dark mode, fields and day grid.
3. Create two overlapping local timed events for 1–3 minutes later, add a note, restart (via tray Quit and dev launch), verify persistence.
4. Allow notifications in macOS System Settings, ensure appropriate signing. Stay active and verify native alert with sound; click "Побачив" in the notification (if action is not directly shown, expand the notification). Confirm status persists and repeats stop.
5. Leave a second event unacknowledged; verify repeat after configured interval and native/window acknowledgement. Try optional popup disabled/enabled and notification failure fallback.
6. Test sleep & wake: recent missed event is caught up and can be acknowledged. All-day events do not alarm.
7. Connect a test Google account from Desktop OAuth client; sync, verify hourly and all-day imports, recurrence, local notes survive resync; temporarily disable Internet, verify cache remains; reschedule a Google event and confirm re-import resets notification state.
8. Set an HTTPS test webhook receiver that verifies HMAC and dedups delivery id; exercise create/update/fire/ack, fail with 503 then accept, check retries and that repeat reminders emit only one event.fired.
9. Turn on read API; test curl with/without valid token, then rotate token. Verify listening address is 127.0.0.1:17379, not 0.0.0.0; disable API and ensure port closes.
10. Build `npm run package:arm64` and `npm run dist:arm64`; check executable architecture, signed bundle, notification behavior, Keychain persistence and login-item functionality on packaged app. Test login-item with real packaged/signing conditions.

## Known MVP constraints

No true device-to-device synchronization, live push notification from Google, server-side OAuth, App Store publishing, or iOS build yet. Polling behavior is not real-time down to the second; tick is 60s. Google sync window is bounded. Pending alarms missed by over 24h do not automatically fire; already-fired events remain outstanding until ack. Calendar uses local wall-clock grid (DST repeated hours not disambiguated). No full-database encryption. Webhook queue diagnostics UI and schema migration framework are future improvements.
