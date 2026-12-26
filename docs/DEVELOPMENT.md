# Daybar — розробка та релізи

Цей документ тільки для розробників та AI coding agents. Для користування готовим застосунком не потрібно встановлювати Git, Node.js, npm або запускати команди.

## Локальна розробка (macOS Apple Silicon)

Потрібні Node.js 24+ і npm, Git та Xcode Command Line Tools.

```bash
git clone https://github.com/viacheslavprokosa/daybar.git
cd daybar
npm ci
npm test
npm run dev
```

Перевірка типізації:

```bash
npm run typecheck
```

## Створення інсталятора

```bash
npm run dist:arm64 -- --publish never
```

Для особистого тестового білда без Developer ID можна явно використати ad-hoc code signing:

```bash
npm run dist:arm64 -- --config.mac.identity=- --publish never
```

Результат — `release/*.dmg`. Архітектура — ARM64. Готовий застосунок містить власне середовище виконання і не залежить від установленого Node.js. Інтерфейс наразі реалізований Electron (HTML/CSS/TypeScript), а не SwiftUI/AppKit.

## GitHub Actions

- Зміни у main та pull requests тестуються на macOS і Linux.
- Ручний запуск workflow Daybar CI створює DMG та SHA-256 у GitHub Actions artifacts.
- Для публікації тестового інсталятора створіть гілку `release/vX.Y.Z` (версія має збігатися з package.json) та push. Workflow після тестів збере DMG, перевірить arm64, code signature і вміст дискового образу, а потім опублікує **pre-release** з DMG та SHA-256. Наявний тег/реліз не перезаписується. Альтернативно можна вручну запустити workflow з параметром publish_preview.
- Звичайний push у main не публікує новий реліз.
- Майбутні версії повинні мати новий номер версії, щоб користувач міг відстежувати оновлення.

## Підписання для публічного розповсюдження

Перші збірки для перевірки позначаються як pre-release: ad-hoc signature, без Apple notarization. Це не є підписом Developer ID. macOS може показати попередження або не дозволити запуск; функції Keychain, login item та системні нотифікації можуть потребувати стабільного Developer ID підпису. Не вимикайте Gatekeeper.

Для повноцінної дистрибуції потрібні Developer ID Application certificate і Apple notarization. Додайте підписання до CI через захищені GitHub Actions secrets, не в репозиторій. Перевірте встановлення і сповіщення на реальному Mac за [TESTING.md](TESTING.md).

## Архітектура

[ARCHITECTURE.md](ARCHITECTURE.md) · [INTEGRATIONS.md](INTEGRATIONS.md) · [ROADMAP.md](ROADMAP.md) · [AGENTS.md](../AGENTS.md)

Не комітьте дані календаря, токени, приватні ключі або OAuth credentials.
