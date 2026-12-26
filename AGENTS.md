# Daybar — agent instructions

## Product contract

- Native SwiftUI/AppKit macOS app for Apple Silicon; macOS 13+, SwiftPM. Ship a verified ARM64 .app in a DMG. User installation must not require developer tooling or Terminal.
- Local calendar is the only event source. No Electron, WebView, Tauri, Node.js runtime, Google Calendar or OAuth.
- Keep interface and user documentation in Ukrainian. Preserve menu bar, hourly calendar, event editor, notes, acknowledgement, native notification action/audio and optional reminder window. Never regress the already-working M1 notifications.
- Read README.md and relevant docs/ before work; for mobile read docs/ROADMAP.md. Do not duplicate developer instructions in README.

## Architecture and invariants

- Sources/DaybarCore: DTOs, SQLite, scheduler, Keychain, HTTP API, webhook queue, update catalog. Sources/DaybarApp: SwiftUI/AppKit, state, native notifications and installer. Tests/DaybarCoreTests covers core and integration behavior.
- Keep storage mutations/main app state on the main actor. Network callback state must be synchronized; no unchecked Sendable without a documented invariant. Avoid duplicated logic and new dependencies unless necessary.
- Local SQLite at ~/Library/Application Support/Daybar/daybar-native.sqlite. Never erase or destructively migrate user data. Persist status and notes, use UTC ISO8601 instants and local-day ranges with exclusive end. Editing start resets acknowledgement; editing notes/title/end does not. All-day events do not fire; catch-up for pending timed events is 24h.
- Field validation must be visible inside the editor. Do not show stale validation alerts after successful saving.
- Keychain for secrets. Do not commit credentials, user data or DB files. Webhooks only configured HTTPS, HMAC over exact bytes, no redirects, persistent bounded retries and one first-fire delivery. Never log event payloads or authorization headers.
- Read API binds only 127.0.0.1, disabled by default, bearer auth, GET /events/today, no CORS or write route.
- Updates: user-initiated, fixed repository, newer version, exact release asset, verify GitHub SHA-256/size, bundle ID/version/ARM64/code signature, backup app and preserve quarantine. Never run downloaded scripts or erase user data. GitHub digest is not independent publisher signing. Stable distribution requires Developer ID/notarization and signed update feed.

## Git and CI

1. Start from current `main` on a focused branch. Preserve released tags/assets and history; no force pushes. Make changes, update tests/docs and open a PR. Merge only after successful checks and appropriate approval.
2. Run `swift test -Xswiftc -warnings-as-errors` and `bash scripts/package.sh` on macOS. CI may use an Intel host to compile the ARM64 artifact, but distinguish host tests from actual Apple Silicon execution. Never claim untested UI or macOS permissions.
3. Keep official Actions pinned to reviewed immutable SHAs with Node 24, minimal permissions, concurrency cancellation and explicit timeouts. Do not hide warnings. Avoid duplicate builds and keep artifacts out of Git.
4. For a new preview: bump VERSION and bundle version, create `release/native-vX.Y.Z` from validated main (or dispatch CI from main with publish_preview). Publish only after tests, architecture, signature, mounted DMG and checksum pass. Existing tags/releases are immutable; CI must not replace them.
5. For stable releases, verify on actual Apple Silicon including notifications, update/restart, user data, Keychain and permissions. Do not disable Gatekeeper. Link the verified published DMG for users; disclose remaining limitations.

## Mobile roadmap

Use SwiftUI with shared portable DTOs and contracts. AppKit/menu bar remain macOS-only. iOS/iPadOS background scheduling and notifications require their own platform implementation; no implicit cloud sync.
