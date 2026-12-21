<h1 align="center">AI Assistant</h1>

<p align="center"><strong>A local-first personal AI assistant for macOS, iOS and Android</strong></p>

<p align="center"><strong>English</strong> · <a href="README_CN.md">简体中文</a> · <a href="README_JA.md">日本語</a> · <a href="README_ES.md">Español</a></p>

<p align="center"><a href="https://fnzero.dev">Website</a> · <a href="https://t.me/open_fnzero">Telegram</a> · <a href="https://discord.gg/jgQagg72ws">Discord</a></p>

<p align="center">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-07785C"></a>
  <a href="desktop/"><img alt="Electron" src="https://img.shields.io/badge/macOS-Electron-243447?logo=electron"></a>
  <a href="mobile/"><img alt="Flutter" src="https://img.shields.io/badge/iOS%20%2B%20Android-Flutter-175EA8?logo=flutter"></a>
  <a href="runtime/"><img alt="DeepSeek DSH" src="https://img.shields.io/badge/runtime-DeepSeek%20DSH-405BC4"></a>
</p>

Turn a booking email into a trip, check a bank statement before adding it to your ledger, or send a coding task from your phone to a paired Mac. The **Electron desktop app** runs the DeepSeek DSH agent. The **Flutter client** can manage tasks and finances independently.

**Beta.** The desktop app and local web admin open in English by default. Use the language menu in the top right to switch to Simplified Chinese, Japanese or Spanish. The Flutter app and some system messages are still in Chinese.

[Quick start](#start) · [Mobile guide](mobile/README.md) · [Roadmap and verification](docs/development-plan.md) · [Issues](https://github.com/Lumo-Suite/AI-Assistant/issues)

![The macOS travel planner with a sample Tokyo itinerary, local time zone, hotel budget and departure checklist](docs/travel-en.png)

## What you can do

| Workflow | Example |
| --- | --- |
| Email and calendar | Connect Gmail, Outlook or IMAP, track unanswered mail, and check meeting conflicts in Google Calendar or Microsoft 365. |
| Personal finance | Import CSV, Excel, text-based PDF statements and receipt images. Review duplicates, refunds and credit card repayments. |
| Travel planning | Review flight and hotel details from emails, track cancellation deadlines and save official entry guidance offline. |
| Notes and documents | Extract action items, import shared Notion pages and search local documents. Preview meeting notes before sharing to Slack or Teams via webhook. |
| Remote coding | Pair a phone with a trusted project, inspect proposed changes and approve builds. Review GitHub issues, pull requests and Actions runs. |
| Device sync | Exchange encrypted ledger updates over a local network. Compare competing amounts or review a deletion before confirming. |

<a id="start"></a>

## Quick start

Clone the repository once. Choose either client below. Start each set of commands at the repository root.

```sh
git clone https://github.com/Lumo-Suite/AI-Assistant.git
cd AI-Assistant
```

### Flutter client · iOS and Android

Use Flutter 3.47.1 with Dart 3.13.1. Start an Android emulator with the Android SDK and JDK 21, or an iOS simulator with Xcode on macOS.

```sh
cd mobile
flutter pub get
flutter devices
flutter run
```

**Try it without an API key.** Make the [sample CSV](mobile/examples/账单示例.csv) available in the device's file picker. In Finance (财务), open the import menu and select the file. Compare the two ¥28.50 lunch entries, keep one and check the ¥3.00 subway fare and ¥100.00 income. Confirm only the rows you want to save. [More sample files](mobile/examples/) include a PDF statement and an invoice.

### Desktop agent · macOS

Use Node.js 24.2 or newer, pnpm 10.28.2 and Xcode Command Line Tools with Swift. The desktop build includes a native macOS helper.

```sh
pnpm install --frozen-lockfile
pnpm start
```

1. Open Settings (设置) → Model services (模型服务) → Add model (添加模型).
2. Enter the provider's base URL, model ID and API key if required. The default example is `https://api.deepseek.com` with `deepseek-chat`. The client appends `/chat/completions`.
3. For mail and project settings, choose 本机网页管理 → 打开本机管理页. The browser console runs on this Mac using a short-lived local session.

## Data and permissions

- Model requests can include selected documents, email excerpts and project files. Check the provider and review content before sending.
- Keep the admin page and pairing codes private. Pair only on a trusted network. Build scripts run with your computer account's permissions.
- OAuth integrations need provider configuration. Background refresh depends on OS scheduling. Live bookings, delivery and hardware behavior still need provider and device testing. Check the [verification notes](docs/development-plan.md) before relying on them.

## Development

[Desktop services](desktop/) · [React UI](src/) · [DSH runtime](runtime/) · [Flutter app](mobile/lib/) · [Tests](tests/). Run these checks from the root on macOS after installing the desktop dependencies.

```sh
pnpm test
pnpm build
pnpm test:admin
cd mobile
flutter pub get
flutter analyze
flutter test
```

For bug reports, include the platform, reproduction steps and expected result. Use synthetic data. Keep API keys, personal records and pairing links out of issues and pull requests.

## License

Project code is available under the [MIT License](LICENSE). The bundled Noto Sans SC font is covered by the [SIL Open Font License](mobile/assets/office/OFL.txt). Other dependencies retain their own licenses.
