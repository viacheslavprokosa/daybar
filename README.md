# Daybar

Мінімалістичний планувальник для macOS Apple Silicon (M1 та новіші). Працює в menu bar, без постійно відкритого вікна; основне джерело подій — Google Calendar, із локальним SQLite-кешем та нагадуваннями, які потребують підтвердження.

**Версія 0.1.0 — MVP.** TypeScript (strict), Electron 45 (Node 24), SQLite через вбудований `node:sqlite`. Інтерфейс українською, без важких UI-фреймворків.

## Що вже реалізовано

- Нативний menu bar, приховане основне вікно, запуск при вході за бажанням.
- Денний календар із погодинною сіткою, навігацією по днях, подіями на весь день, переглядом і локальними примітками.
- Локальні події: створення, зміна та видалення. Google-події: імпорт, перегляд і редагування **локальних** приміток.
- Google OAuth 2.0 Desktop app через системний браузер, PKCE S256, state, ephemeral loopback callback, offline refresh token.
- Імпорт primary calendar (з розгорнутими повторюваними подіями) за діапазон від 7 днів у минулому до 31 дня вперед, автоматичне оновлення кожні 5 хвилин. Офлайн відображається останній кеш.
- Scheduler працює в main process кожні 60 секунд та після виходу зі сну. Нагадування повторюється через настроюваний інтервал (типово 3 хв) до кнопки «Побачив».
- Системне сповіщення зі звуком і дією «Побачив»; опціональне вікно-сповіщення з кнопкою підтвердження.
- Webhooks: `event.created`, `event.updated`, `event.fired`, `event.acknowledged`; транзакційна SQLite outbox, HMAC-SHA256, доставка із повторними спробами.
- Локальний read API: `GET http://127.0.0.1:17379/events/today`, вимкнений за замовчуванням, Bearer-токен.

## Запуск на Mac M1 / arm64

Потрібні macOS, Git, Node.js 24+ arm64 та npm. Перевірте, що термінал не працює під Rosetta:

```bash
uname -m
node -p process.arch
# Очікується: arm64 в обох випадках

git clone https://github.com/viacheslavprokosa/daybar.git
cd daybar
npm ci
npm test
npm run dev
```

Після запуску знайдіть іконку календаря в menu bar. Натисніть її → **Відкрити Daybar**. «Закрити» ховає вікно, а «Вийти з Daybar» завершує фонову роботу.

### Збірка застосунку

Робіть збірку на Apple Silicon Mac, а не шляхом крос-компіляції з Linux. За необхідності встановіть Xcode Command Line Tools: `xcode-select --install`.

```bash
npm run package:arm64
# release/mac-arm64/Daybar.app
open release/mac-arm64/Daybar.app

npm run dist:arm64
# release/*.dmg
```

Для перевірки архітектури:

```bash
file release/mac-arm64/Daybar.app/Contents/MacOS/Daybar
```

Нативні macOS notifications використовують UNNotification і потребують code signing. Electron-builder може виконати локальне/ad-hoc підписання відповідно до середовища; для стабільної поведінки, розповсюдження, Keychain і login item налаштуйте **Developer ID Application** signing та notarization. Не відключайте Gatekeeper. За потреби перевірте підпис через `codesign --verify --deep --strict --verbose=2 release/mac-arm64/Daybar.app`. У System Settings → Notifications дозвольте Daybar показ банерів/alerts, звуки, кнопки дій (системна видимість може залежати від стилю).

Якщо macOS не показує нативне сповіщення, програма при отриманні події `failed` відкриє fallback reminder та спробує подати системний звук. Навіть без нативної action кнопка «Побачив» працює у вікні.

## Google Calendar

1. У [Google Cloud Console](https://console.cloud.google.com/) створіть власний проєкт.
2. Увімкніть Google Calendar API.
3. Налаштуйте OAuth consent screen (для особистого тестування додайте свій Google email як test user, якщо потрібно).
4. Створіть OAuth Client ID типу **Desktop app**.
5. Daybar → Налаштування → Google Calendar. Введіть client ID і client secret із Desktop OAuth credentials, якщо Google його надав.
6. Натисніть «Підключити Google», підтвердьте доступ у системному браузері.
7. Події імпортуються автоматично. Для ручного оновлення натисніть «Імпортувати зараз».

Scope: `https://www.googleapis.com/auth/calendar.events.readonly`. Не потрібно передавати Google пароль застосунку. OAuth credentials і токени не слід комітити. Refresh token, client secret, webhook secret та API token шифруються через Electron safeStorage, який на macOS використовує Keychain.

У MVP немає двосторонньої синхронізації: локальна примітка не змінює Google-опис. Disconnect видаляє локальний токен і залишає кеш для читання; для відкликання доступу також можна скористатися налаштуваннями Google Account. Імпорт не видаляє кеш поза діапазоном, а відсутні в повністю отриманому snapshot події в діапазоні стають неактивними. Підтвердження та примітки зберігаються при повторному імпорті; перенесення початку скидає статус, щоб подія могла спрацювати повторно.

## Webhook + API

Див. [docs/INTEGRATIONS.md](docs/INTEGRATIONS.md) для JSON-контракту, HMAC verification, механізму ретраїв та прикладів HTTP-запитів.

## Тестування

```bash
npm run typecheck
npm test
```

Тести перевіряють бізнес-логіку, кеш, транзакційну чергу, OAuth із мокованим Google API, scheduler, ack, HMAC, HTTP API і повторний запуск SQLite. Деталі native smoke test — [docs/TESTING.md](docs/TESTING.md).

## Розробка та майбутні версії

- [AGENTS.md](AGENTS.md) — інструкції для ChatGPT/Codex та інших AI coding agents.
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — компоненти, інваріанти, потоки даних.
- [docs/ROADMAP.md](docs/ROADMAP.md) — наступні кроки, iPhone/iPad та синхронізація між пристроями.
- [docs/TESTING.md](docs/TESTING.md) — автоматизовані та ручні перевірки.

Не комітьте `node_modules`, `dist`, `release`, дані календаря, credentials або токени. Репозиторій доступний публічно; ліцензію визначає власник репозиторію.
