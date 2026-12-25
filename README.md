<h1 align="center">AI Assistant</h1>

<p align="center"><strong>Open-source personal AI assistant for macOS, iOS and Android</strong></p>

<p align="center"><strong>English</strong> · <a href="README_CN.md">简体中文</a> · <a href="README_JA.md">日本語</a> · <a href="README_ES.md">Español</a></p>

<p align="center"><a href="https://fnzero.dev">Website</a> · <a href="https://t.me/open_fnzero">Telegram</a> · <a href="https://discord.gg/jgQagg72ws">Discord</a></p>

<p align="center">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-07785C"></a>
  <a href="desktop/"><img alt="Electron" src="https://img.shields.io/badge/macOS-Electron-243447?logo=electron"></a>
  <a href="mobile/"><img alt="Flutter" src="https://img.shields.io/badge/iOS%20%2B%20Android-Flutter-175EA8?logo=flutter"></a>
  <a href="runtime/"><img alt="DeepSeek DSH" src="https://img.shields.io/badge/runtime-DeepSeek%20DSH-405BC4"></a>
</p>

**From your phone, ask your Mac to fix a failing test.** Review the proposed changes before writing files, approve the test run on your Mac and follow the result on your phone. The same assistant can turn a flight confirmation into an itinerary, flag a possible duplicate charge and pinpoint the first day your balance could fall short.

AI Assistant combines a **local-first AI agent** powered by DeepSeek DSH with a standalone **Flutter app**. Use the phone on its own for personal finance, email and travel. Pair it with a Mac for remote coding and GitHub workflows.

[Quick start](#start) · [Remote coding](#coding) · [Personal finance](#finance) · [Automation](#automation) · [Travel](#travel) · [Mobile guide](mobile/README.md) · [Issues](https://github.com/Lumo-Suite/AI-Assistant/issues)

<a id="coding"></a>

## Remote AI coding and GitHub Actions

> “Add a regression test for importing the same bank transaction twice. Show me the proposed changes before writing any files.”

1. **Pair one project.** Open **Remote work** on your Mac and scan the QR code on your phone. Start with a trusted repository or create a Node.js project with sample tests.
2. **Review the work.** Queue tasks, inspect proposed edits and approve or reject writes. Confirm test and build commands on the Mac, then check logs and results from your phone.
3. **Collaborate on GitHub.** With GitHub CLI connected, create issues and remote branches, open draft pull requests from pushed branches, comment on diffs and monitor Actions runs. Each GitHub write requires approval on the Mac.

For a machine without the desktop UI, run the [standalone Node.js project server](desktop/project-server.mjs) on a trusted LAN for edits, tests and builds. GitHub integration runs through the Mac app.

<a id="finance"></a>

## Personal finance, payment screenshot OCR and cash flow forecasts

**Will you have enough to cover your next card payment?** The mobile app projects your balance over **30 or 90 days** using credit card payments and subscription renewals. Inspect the first projected shortfall and the charges behind it.

| Task | What the mobile app does |
| --- | --- |
| Import statements | Read payment screenshots on device, import CSV, Excel (.xlsx) and text-based PDFs, or collect bills from IMAP mailboxes in the background. |
| Reconcile expenses | Compare possible duplicates, link a PDF or XML invoice to an existing payment and track refunds and reimbursements. |
| Plan ahead | Spot subscription price increases, track savings goals and investment positions, and compare loan repayment schedules. |
| Sync devices | Exchange encrypted ledger updates over a local network. Review conflicting amounts and deletions before accepting them. |

**Try it without a model key.** Import the [sample CSV](mobile/examples/账单示例.csv), keep one of the two ¥28.50 lunches and confirm the subway fare and income. The three transactions should add **¥68.50** to your balance. [Try an Excel workbook, PDF statement or invoice](mobile/examples/).

<a id="automation"></a>

## Email, calendar and workflow automation

Start the day with a briefing on meetings, important mail, upcoming payments and travel. The mobile [rules engine](mobile/lib/workflows.dart) has **12 triggers**, including flight confirmations, expiring passports and failed builds. Preview the tasks a rule would create before enabling it.

| Workflow | Connected tools and actions |
| --- | --- |
| Unified inbox | Connect Gmail, Outlook or custom IMAP. Track who owes a reply, draft a response and set a follow-up deadline. |
| Meetings | Check conflicts in Google Calendar or Microsoft 365, extract action items and review notes before sharing via Slack or Microsoft Teams webhooks. |
| Personal knowledge base | Import shared Notion pages on mobile. Search local Office documents on Mac and choose which documents the agent can cite. |
| Web monitoring | Follow RSS, Atom and static web pages by keyword. Read changed passages and open the original source. |

<a id="travel"></a>

## Travel planning from booking emails

Extract flight and hotel details from supported confirmation emails. Check local times, plan each day against a budget and set a reminder before free cancellation ends. On mobile, save official entry and transit guidance for offline access.

![The macOS travel planner with a sample Tokyo itinerary, local time zone, hotel budget and departure checklist](docs/travel-en.png)

## Desktop AI agent, browser automation and MCP

The [macOS agent](runtime/assistant.mjs) can organize files in a selected folder, fill forms in an isolated Chrome session, interact with Mac apps and run scheduled tasks. Add local skills or connect **Model Context Protocol (MCP)** servers through the [tool settings](src/panels.tsx). Choose a model endpoint compatible with OpenAI Chat Completions. The local web console manages models, mail accounts and remote sessions.

**Beta · Languages.** The desktop app and web console default to English and also support Simplified Chinese, Japanese and Spanish. The Flutter app and some system messages are primarily in Chinese.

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

Open **Finance (财务)** on the phone and use the import menu in the top right. Start with the [sample CSV](mobile/examples/账单示例.csv) in your device’s file picker.

### Desktop agent · macOS

Use Node.js 24.2 or newer, pnpm 10.28.2 and Xcode Command Line Tools with Swift. The desktop build includes a native macOS helper.

```sh
pnpm install --frozen-lockfile
pnpm start
```

1. Open **Settings → Model services → Add model**.
2. Enter the provider's base URL, model ID and API key if required. The default example is `https://api.deepseek.com` with `deepseek-chat`. The client appends `/chat/completions`.
3. Under **Settings → Local web console**, choose **Open local console** to manage mail accounts, models and remote sessions. The browser uses a short-lived session on this Mac.

**First agent task.** Choose a folder of sample files when prompted. Try “List the files in this folder, group them by project and suggest a folder structure. Leave the files untouched.” You can inspect the [available tools](desktop/tools.mjs) and disable individual tools under **Skills**.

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
node tests/check-languages.mjs
cd mobile
flutter pub get
flutter analyze
flutter test
```

For bug reports, include the platform, reproduction steps and expected result. Use synthetic data. Keep API keys, personal records and pairing links out of issues and pull requests.

## License

Project code is available under the [MIT License](LICENSE). The bundled Noto Sans SC font is covered by the [SIL Open Font License](mobile/assets/office/OFL.txt). Other dependencies retain their own licenses.
