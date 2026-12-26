# Architecture

## Boundaries
Daybar intentionally has a simple composition root, not a dependency-injection framework. The main process owns the mutable state. Renderer processes receive typed DTOs and call an allowlisted preload API.

```mermaid
flowchart TD
    G[Google Calendar API] <-->|OAuth / read only| C[GoogleCalendarClient]
    UI[Renderer + reminder window] <-->|Typed IPC| M[Electron main / composition root]
    C --> DB[(SQLite: events, settings, outbox)]
    M --> DB
    S[Scheduler] --> DB
    S --> N[NotificationManager]
    N -->|Acknowledge| M
    DB --> W[WebhookService]
    W -->|HTTPS + HMAC| R[Configured receiver]
    A[Loopback read API] --> DB
    K[Keychain-backed safeStorage] --> C
    K --> W
    K --> A
```

## Source map

| Module | Responsibility |
| --- | --- |
| shared/model.ts | Shared DTOs, event statuses, IPC contract |
| shared/dates.ts | Local day boundaries and normalization |
| main/index.ts | Window/tray lifecycle, IPC registration, settings, dependency wiring |
| main/storage.ts | SQLite schema, event mutations, atomic outbox, import reconciliation |
| main/secrets.ts | Encrypt/decrypt secret values through Keychain-backed safeStorage |
| main/google.ts | Browser OAuth + PKCE, refresh, paginated primary-calendar reads |
| main/scheduler.ts | 60-second ticks, catch-up, repeat interval, state transition |
| main/notifications.ts | Native OS notification, popup fallback, callback and cleanup |
| main/webhooks.ts | Persistent outbound delivery, HMAC, retry and dead-letter state |
| main/http-api.ts | Local read-only endpoint and bearer validation |
| main/preload.ts | Allowlisted renderer API |
| renderer/ | Calendar and settings, reminder window; DOM + CSS only |

## State and invariants

`pending → fired → acknowledged`. Scheduler checks timed events with start within last 24h and due now. On first fire it sets firedAt and lastAlertAt in SQLite and creates event.fired outbox record. Subsequent repeats after repeatMinutes only update lastAlertAt. Acknowledgement updates acknowledgedAt, enqueues once, and closes the matching native notification. On a restart, persisted fired events resume repeats until acknowledged. Pending events missed by more than 24h are not fired automatically. All-day entries display without alarms.

Changing an event's start or all-day status resets a previous state to pending. Edits to description, notes, title, or end do not reset ack. Google cancellation or disappearance from a successfully fetched snapshot deactivates the corresponding cache row. Out-of-window items are retained. User notes are never overwritten by Google.

All timestamps are ISO UTC; day query boundaries use the system timezone and exclusive end. The grid represents local wall-clock hours; DST fold display is not disambiguated in this MVP. Google all-day date values are interpreted as local calendar dates.

## Storage

SQLite at Electron `app.getPath('userData')/daybar.sqlite` (usually `~/Library/Application Support/Daybar/daybar.sqlite` on macOS). WAL mode and indexed range/status queries. One writer in the main process. Do not put database files under Git. The database contains calendar data as local plaintext, protected by user directory permissions, *not* full database encryption; FileVault is recommended for device-at-rest protection.

- events: id, source, title/description/notes, UTC range, all_day, status, fired_at, acknowledged_at, last_alert_at, active, updated_at
- settings: key/value; secret.* values are encrypted via Keychain-backed Electron safeStorage
- outbox: delivery id, immutable JSON payload, destination, attempts, next attempt, delivery time, dead-letter and last error

Schema v0.1 uses CREATE TABLE IF NOT EXISTS; add a proper schema_version migration sequence before modifying existing schemas. Never run destructive migrations.

## Security / limits

Renderer is sandboxed and loads only local files; uses textContent, explicit CSP, no remote pages, named IPC handlers with sender validation and input validation. The browser OAuth redirect server binds 127.0.0.1 with an ephemeral port and verifies a random state plus PKCE. API secrets, HMAC and token remain in the main process except explicit user-requested token copy. Google app client secret is stored locally, not treated as an authenticating server secret for a public client.

Webhook receiver gets event DTO including notes and descriptions. Users must explicitly set its HTTPS URL + secret. No automatic external destination. Retries persist, max 8 failures; dead records remain in DB. Changing settings cancels pending old deliveries; an already-running HTTP request may finish.

The local process is not a macOS launch daemon and does not run while shut down or powered off. Resume triggers a scheduler check. System notification permission, Focus, sleep and code signing can affect delivery. Native behavior requires real Mac validation.
