# Архітектура Daybar Native

- Sources/DaybarCore/Models.swift: типізовані DTO, дата та статуси.
- Storage.swift: SQLite3 WAL, події, налаштування, transactional outbox.
- Secrets.swift: Keychain, secure random, CryptoKit HMAC.
- Scheduler.swift: due, repeat, ack, вебхук worker.
- HTTP.swift: Network.framework loopback GET API, Bearer, no redirects.
- Updates.swift: порівняння версій, валідація метаданих GitHub Releases, SHA-256 та ARM64 Mach-O.
- Sources/DaybarApp/UpdateManager.swift: явна перевірка й встановлення нової версії, локальна резервна копія .app, перезапуск, без змін у базі даних.
- Sources/DaybarApp/PlannerModel.swift: композиція, @MainActor, таймери, sleep/wake.
- Notifications.swift: UserNotifications, нативні дії та fallback.
- DaybarApp.swift: AppKit NSStatusItem, NSWindow та NSPanel, SwiftUI lifecycle.
- PlannerView.swift: нативний SwiftUI календар, події, налаштування, ack.

## Дані й поведінка

Дані зберігаються у ~/Library/Application Support/Daybar/daybar-native.sqlite. SQLite в локальному каталозі з permissions 0700, не повністю зашифрована (FileVault допомагає захисту пристрою). Секрети API/webhook — Keychain. Доступ до Google Calendar або будь-яких сторонніх джерел відсутній.

Pending → fired → acknowledged. Щохвилини перевіряємо активні timed події; pending catch-up 24 год, повтори fired до ack. Після старту та пробудження є додатковий tick. All-day — без сигналу. Перенесення початку скидає ack; notes/title/end не скидають його. UTC ISO8601 у DTO, повний день за локальною timezone. DST repeated hours у сітці не розділені.

Outbox записується в SQLite разом зі зміною події. Перший fire лише один webhook. HMAC на точних байтах payload, HTTPS без redirect, max 8 failures з backoff. Зміна ключа/URL скасовує застарілу чергу. Відправлений in-flight запит скасувати неможливо.

Read API disabled by default, Network framework NWListener binds IPv4 loopback, bearer auth constant-time, only GET /events/today, no CORS. Не публікувати цей порт в інтернеті. Дані передаються зовнішньому отримувачу лише після вибору destination користувачем.

Застосунок працює поки не завершено процес або поки Mac активний. Не гарантує фонові таймери під час sleep чи shutdown. UI SwiftUI + AppKit, без HTML/Electron/Chromium.
