# Daybar — AI coding agent handoff

## Goal
Maintain a macOS Apple Silicon menu-bar planner with local-first calendar data, Google Calendar read-only import, acknowledgement-first reminders, signed outbound webhooks, and a loopback read API. Preserve the lightweight Electron/TypeScript architecture unless the owner explicitly requests a migration.

Read `README.md`, `docs/DEVELOPMENT.md`, `docs/ARCHITECTURE.md`, `docs/INTEGRATIONS.md`, and `docs/TESTING.md` before changing behavior. For mobile requests, also read `docs/ROADMAP.md`.

## Engineering rules
- TypeScript strict; use small focused modules and explicit types. Prefer the standard Node/Electron APIs and avoid extra dependencies unless justified.
- `src/shared` is portable domain/contracts. Do not import Electron, SQLite, platform UI, or filesystem code into shared code. If a change is reusable across mobile and desktop, place its pure logic here.
- `src/main` owns secrets, networking, scheduler, persistence and privileged runtime APIs; the renderer never directly accesses these.
- Keep Electron `contextIsolation: true`, `nodeIntegration: false`, sandbox enabled, CSP restricted, and navigation disabled. Add only named, validated IPC calls through preload. No arbitrary IPC or shell execution.
- Never commit secrets, OAuth client JSON, user calendar data, DBs, tokens, private keys, or network payloads. Use Keychain-backed safeStorage; keep calendar OAuth read-only until the owner requests otherwise.
- Event timestamps are persisted as UTC ISO strings; display them in local time. `endAt` is exclusive for range overlap. All-day events do not fire by default. Keep DST and timezone tests.
- Acknowledgement is atomic and idempotent after firing. It stops every repeat and closes matching notification. Only the first pending→fired transition creates an event.fired webhook. Repeat signals must not duplicate business events.
- Preserve local notes and ack status on unchanged Google snapshots. Reset notification status only if schedule changes (start/all-day). Import deletion reconciliation only after all pages succeed; never erase cache due to offline/network errors.
- Write webhook outbox records in the same DB transaction as state changes. Never send without user-configured HTTPS endpoint and secret. Sign exact UTF-8 bytes; no redirects; retry persistently. Do not log body, Authorization or secret values.
- Keep the read API loopback-only, disabled by default, bearer-authenticated, no CORS, no write methods. Never expose it publicly by binding to all interfaces. External integrations require a separate authenticated HTTPS gateway with explicit owner consent.
- User-facing UI is Ukrainian. Preserve macOS minimal design, keyboard accessibility and light/dark theme.
- For release behavior do not weaken Gatekeeper, signing, notarization or Keychain requirements. Test on a real arm64 Mac before claiming native functionality verified.

## Product delivery
- The owner's expected deliverable is an installable macOS ARM64 DMG containing a standalone Daybar.app, not a development server or instructions to run npm. Keep the top-level README focused on downloading, installing and opening the application; isolate developer commands in docs/DEVELOPMENT.md.
- Use GitHub Actions to produce a verified DMG; provide an installable release asset for release requests. A pre-release must explicitly disclose ad-hoc signing and missing Apple notarization. Do not publish a production-ready claim without the actual native acceptance tests and Developer ID distribution signing.
- Electron is a self-contained desktop application runtime, not a SwiftUI/AppKit UI. Be honest about this distinction; if the owner requests migration to native Swift, plan it explicitly.

## Workflow for changes
1. Inspect relevant source, tests and docs. Confirm requirements and compatibility.
2. Create a focused branch, e.g. `fix/notification-retry` or `feat/mobile-contract`. Avoid unrelated refactors.
3. Update source and targeted tests. Add DB migrations for schema changes; never drop user's persisted data.
4. Execute `npm ci`, `npm run typecheck`, `npm test`. For renderer or native changes perform the appropriate smoke tests in docs/TESTING.md on macOS arm64.
5. Update docs (especially API contract or data model) and explain any new configuration or limitations.
6. Commit with a clear message, open a PR if desired. Describe tests actually executed and tests still requiring macOS. Do not claim a build was tested when it wasn't.

## Where to work
- Google OAuth/sync: `src/main/google.ts`
- Scheduling: `src/main/scheduler.ts`
- Native notifications: `src/main/notifications.ts`
- Webhook delivery: `src/main/webhooks.ts`
- Read API: `src/main/http-api.ts`
- Data, notes, acknowledgement, outbox: `src/main/storage.ts`
- Secret storage: `src/main/secrets.ts`
- IPC runtime: `src/main/index.ts`, `preload.ts`, `validation.ts`
- Shared data types/date helpers: `src/shared`
- Desktop UI: `src/renderer`, assets in `assets`
- Tests: `tests/core.test.ts`
