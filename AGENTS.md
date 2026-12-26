# Daybar — AI coding instructions

## Product and constraints
Maintain a true native Apple Silicon macOS app using SwiftUI/AppKit and Swift. Deliver a standalone .app via a verified ARM64 .dmg. Installation must not require terminal, npm, Git, Node or a browser. Do not reintroduce Electron, Tauri/WebView, JavaScript runtime or Google Calendar/OAuth. Its own local calendar is the primary and only data source. User-facing UI and simple installation README are Ukrainian.

Read README.md, docs/DEVELOPMENT.md, docs/ARCHITECTURE.md and docs/INTEGRATIONS.md before changes. For iOS/iPad read docs/ROADMAP.md. Keep developer instructions separate from the user README.

## Engineering
- SwiftPM targets DaybarCore (Foundation/SQLite/Network/CryptoKit/Keychain) and DaybarApp (SwiftUI/AppKit).
- Model mutations, scheduler and SQLite run on the main actor in app runtime. Keep UI/state logic separate from native notification and networking services. Add or improve tests for changed behavior.
- UTC timestamps (ISO8601), local calendar day ranges, end exclusive. SQLite transactions and persistent acknowledgement; repeat signals do not create duplicate fire webhooks; reschedule start resets status, notes/title/end do not.
- Local-only storage by default. Never commit user data, secrets, database, signing credentials. Use Apple Keychain.
- Outbox atomically records event changes only when user configures HTTPS + secret; sign exact JSON bytes, no redirects; persistent retries. Do not log event payload, Authorization or secrets.
- Read API stays 127.0.0.1 only, disabled by default with Bearer authentication, no CORS and no write access. Never expose it by binding 0.0.0.0.
- Updates: user-initiated only, fixed repository, newer version, exact release asset, SHA-256/size, verify app bundle ID/version/ARM64/code signature, backup, keep Gatekeeper quarantine. Never run downloaded scripts or erase user data. GitHub digest is not independent publisher signing; before stable distribution migrate to Developer ID/notarization and signed update feed.
- Preserve menu-bar behavior, native UserNotifications action, fallback acknowledgement panel, light/dark theme.
- Keep actual DMG packaging workflow and test arm64 architecture, app bundle, mounted image and signature. Public release with Developer ID/notarization when credentials provided; mark ad-hoc preview honestly. Do not disable Gatekeeper or claim untested interactions.
- A future iOS/iPad app must be SwiftUI with platform-appropriate notifications and background limits, not a desktop port. Share DTOs, pure logic and contracts.

## Workflow
1. Inspect relevant source and docs. Confirm requirements.
2. Make changes on a focused branch, add tests. Never destructively migrate data.
3. Run swift test and scripts/package.sh on macOS ARM64. Check native UI and permission interactions on real Mac.
4. Update docs and version when releasing. Give user the actual DMG asset in GitHub Releases (never just developer commands).
5. Describe checks actually run and outstanding native manual tests. Build artifacts remain uncommitted.

Release/native-vX.Y.Z branch triggers package and preview publication only after successful checks. Normal main builds don't publish. Do not overwrite released version assets silently.
