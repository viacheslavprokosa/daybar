# Розробка Daybar Native

SwiftPM-проєкт: macOS 13+, SwiftUI/AppKit, SQLite3, Keychain, UserNotifications, Network, CryptoKit. Жодного Electron, WebView, Node або JS-рантайму.

Для розробника: Apple Silicon Mac з Xcode / Command Line Tools.

```bash
swift test
bash scripts/package.sh
open release/Daybar-macos-arm64.dmg
```

Скрипт створює arm64 executable, .app, іконку, ad-hoc signature і DMG зі стандартним перетягуванням у Applications. Перевіряє архітектуру, підпис і вміст змонтованого образу.

## Релізи

GitHub Actions `Daybar Native` зазвичай тестує на macos-15 ARM64. Якщо Apple Silicon runner недоступний, preview можна зібрати на macos-15-intel: тести виконуються на x86_64, але скрипт компілює та перевіряє ARM64 DMG. Поточні push-запуски гілок native release тимчасово використовують цей резервний runner; перевірка ARM64-виконання залишається окремою вимогою перед стабільним релізом. У ручному запуску можна вибрати runner. Для тестового релізу змініть VERSION, створіть гілку `release/native-vX.Y.Z` та push, або вручну запустіть workflow з publish_preview. Release створюється тільки після успішних тестів і перевірки DMG. Не перезаписуйте випущені теги.

Публічне розповсюдження без системних попереджень потребує Developer ID та notarization. Перші збірки — ad-hoc preview. Зберігайте реальні підписні credentials у CI secrets, не в Git.

## Перевірка на справжньому Mac

1. Встановіть DMG, відкрийте Daybar, перевірте menu bar і приховану роботу після закриття.
2. Створіть подію через 1–3 хв, примітку, перезапустіть — дані залишилися.
3. Дозвольте сповіщення. Перевірте звук, повтори, кнопку «Побачив» у нативній нотифікації та панелі. Перезапустіть після ack — повторів немає.
4. Перевірте sleep/wake, декілька паралельних подій, all-day без сигналу, світлу й темну тему.
5. Перевірте вебхуки (HMAC, ретраї, перезапуск), curl API з правильним і неправильним токеном, rotation.
6. Перевірте login item та Keychain. Стабільний Developer ID потрібен для повноцінної дистрибуції.

Тести SwiftPM не замінюють ручну перевірку дозволів macOS або фактичну поведінку Notification Center. Не вимикайте Gatekeeper.
