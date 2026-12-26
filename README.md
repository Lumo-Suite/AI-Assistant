<h1 align="center">AI Assistant</h1>

<p align="center"><strong>Open-source personal AI assistant for macOS, Windows, iOS and Android</strong></p>

<p align="center"><strong>English</strong> · <a href="README_CN.md">简体中文</a> · <a href="README_JA.md">日本語</a> · <a href="README_ES.md">Español</a></p>

<p align="center"><a href="https://fnzero.dev">Website</a> · <a href="https://t.me/open_fnzero">Telegram</a> · <a href="https://discord.gg/jgQagg72ws">Discord</a></p>

<p align="center">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-07785C"></a>
  <a href="desktop/"><img alt="Electron" src="https://img.shields.io/badge/macOS%20%2B%20Windows-Electron-243447?logo=electron"></a>
  <a href="mobile/"><img alt="Flutter" src="https://img.shields.io/badge/iOS%20%2B%20Android-Flutter-175EA8?logo=flutter"></a>
  <a href="runtime/"><img alt="DeepSeek DSH" src="https://img.shields.io/badge/runtime-DeepSeek%20DSH-405BC4"></a>
</p>

**Start with a morning briefing, turn meeting notes into tasks, review code from your phone and reconcile receipts after a trip.** AI Assistant connects your inbox, calendar, documents, personal finances and developer tools.

The **Flutter app** handles daily planning, email and household finances on its own. Pair it with the **local-first AI agent** on your desktop, powered by DeepSeek DSH, to delegate coding tasks, review changes and check builds from your phone.

[Quick start](#start) · [Feature directory](#features) · [Mobile guide](mobile/README.md) · [Issues](https://github.com/Lumo-Suite/AI-Assistant/issues)

<a id="features"></a>

## 88 capabilities across 11 areas

| What I want to do | Explore features |
| --- | --- |
| Read attachments, organize files and fill in forms | [AI agent and computer use](#agent) |
| Plan the day, catch conflicts and track deadlines | [Daily planning and workflow automation](#automation) |
| Turn messages into replies, meetings and follow-up tasks | [Email, calendars and meetings](#mail) |
| Turn screenshots, statements and invoices into a ledger | [Expense tracking and reconciliation](#finance) |
| See where money goes and when funds may run short | [Budgets, assets and cash flow](#money) |
| Compare fares, plan trips abroad and track expenses | [Travel planning and reservations](#travel) |
| Find sources, follow changes and remember deadlines | [Personal memory, knowledge base and monitoring](#knowledge) |
| Track deliveries, warranties, shared tasks and professional contacts | [Shopping, household and career](#life) |
| Schedule care and compare past checkups | [Health tracking and family care](#health) |
| Drive edits, tests, builds and site publishing from your phone | [Remote AI coding and GitHub](#coding) |
| Manage models, mail, paired devices and recovery | [Web admin, sync and privacy](#control) |

**Mobile** means the Flutter app for iOS and Android. **Desktop** means the Electron app for macOS and Windows. **Paired desktop** requires a trusted network and approval on the host. Feature sets vary by client. External services may require an account, permissions or credentials.

<a id="agent"></a>

### AI agent and computer use

| Feature | What the assistant can do | Where |
| --- | --- | --- |
| **AI chat** | Stream replies, switch models, resume conversations and stop generation. | macOS, Windows |
| **Files and images** | Drop files or paste a screenshot for a vision model to analyze. | macOS, Windows |
| **Voice and shortcuts** | Open quick entry with ⌘⇧Space, dictate with ⌘⇧M and choose a voice and playback speed. | macOS, Windows |
| **File management** | List, read, create, move, edit or delete files inside a folder you select. | macOS, Windows |
| **Browser automation** | Open pages, read content, click elements and fill forms in an isolated Chrome session. | macOS, Windows |
| **Desktop apps** | Inspect windows, type, click and capture screenshots with system permission. | macOS, Windows |
| **Skills and MCP** | Import local skills, connect Model Context Protocol servers over Streamable HTTP and enable tools individually. | macOS, Windows |
| **Chat from your phone** | Pair in chat-only mode without granting project access. Save an answer or split it into tasks. | Paired macOS / Windows |

[AI agent](runtime/assistant.mjs) · [MCP](desktop/tools.mjs)

<a id="automation"></a>

### Daily planning and workflow automation

| Feature | What the assistant can do | Where |
| --- | --- | --- |
| **Tasks and reminders** | Add dated tasks in natural language, review the week, reschedule, complete or defer overdue items. | macOS, Windows, mobile |
| **Bulk task entry** | Paste text or Markdown, preview dates, skip duplicates, import selected tasks and undo. | Mobile |
| **Scheduled AI tasks** | Run a prompt once, daily or weekly. Inspect task history, pause or retry. | macOS, Windows |
| **Daily briefing** | Review your agenda and mail. On mobile, add payments, budgets, trips and project progress. | macOS, Windows, mobile |
| **Notification center** | Review items by source, snooze for an hour, dismiss for today or draft a request for your desktop. | Mobile |
| **Weather and commute** | Check Open-Meteo, plan departure from travel time and buffer, and open maps. Check travel times on selected Hong Kong routes. | Mobile |
| **Rule builder** | Describe rules in Chinese or choose a template. Preview, deduplicate and add local tasks automatically. Inspect runs, retry or undo. | Mobile |
| **12 automation triggers** | Large expenses, monthly reports, invoice matching, flight or hotel emails, card payments, renewals, meeting invitations, minutes, deliveries, failed builds and passport expiry. | Mobile |

Automatic task creation is off by default. Once enabled, checks run at launch and on the active home screen. They skip encrypted ledgers. [Automation rules](mobile/lib/workflows.dart)

<a id="mail"></a>

### Email, calendars and meetings

| Feature | What the assistant can do | Where |
| --- | --- | --- |
| **Multiple accounts** | Connect Gmail, Outlook, Microsoft 365 and custom IMAP accounts. Access Apple Mail on the desktop. | macOS, Windows, mobile |
| **Unified inbox** | Search across accounts, filter unread or starred mail and see which replies are outstanding. | macOS, Windows, mobile |
| **Replies and summaries** | On desktop, extract tasks and deadlines and draft a reply with AI. On mobile, edit a local template and send via your mail app. | macOS, Windows, mobile |
| **Follow-up deadlines** | Link a reminder to the source email, track whose turn it is to reply and close the follow-up. | macOS, Windows |
| **Background mail sync** | Fetch new bills incrementally, refresh inbox previews and reservations and retry failed accounts. | Mobile |
| **Calendar conflicts** | Read system calendars. Mobile also checks overlaps with read-only Google Calendar and Microsoft 365 access. | macOS, Windows, mobile |
| **Meeting minutes** | Turn notes or transcripts recorded with permission into decisions, owners and deadlines. Review tasks before adding them. | macOS, Windows, mobile |
| **Reports and sharing** | Generate reports, preview them and share via the system menu or webhooks for Slack, Teams, Feishu, DingTalk and WeCom. | Mobile |

[↑ Back to features](#features) · [Quick start](#start)

<a id="finance"></a>

### Expense tracking and reconciliation

| Feature | What the assistant can do | Where |
| --- | --- | --- |
| **Quick entry** | Enter a phrase like “午餐 28 元” to prefill a transaction. Review category, date and account. | Mobile |
| **Payment OCR** | Read single payments or multiple transactions from screenshots on device, or paste statement text. | Mobile |
| **Bank statements** | Import UTF-8 CSV, TSV, Excel (XLSX) and text PDFs. Filter, total, confirm batches and undo. | Mobile |
| **Email bills** | Extract transactions from IMAP messages and attachments or select mail via read-only Gmail access. Review before posting. | Mobile |
| **Duplicate detection** | Compare references, dates, amounts and merchants. Link records to existing payments. | Mobile |
| **E-invoices** | Read invoice IDs and totals from PDF or XML. Match across months and flag reused invoices. | Mobile |
| **Reimbursements** | Track approvals, repayments and deduction records manually by project. Export an annual CSV. | Mobile |
| **Refunds** | Track partial refunds, confirm receipt and adjust the original month’s spending. Undo if needed. | Mobile |

**Try it without a model key.** Import the [sample CSV](mobile/examples/账单示例.csv), keep one of the two ¥28.50 lunches and confirm the subway fare and income. The three transactions should add **¥68.50** to your balance. [Try an Excel workbook, PDF statement or invoice](mobile/examples/).

<a id="money"></a>

### Budgets, assets and cash flow

| Feature | What the assistant can do | Where |
| --- | --- | --- |
| **Spending analysis** | Review six months of trends, remaining budget, daily allowance, outliers and possible duplicate charges. | Mobile |
| **Net worth** | Track cash, bank and wallet balances, liabilities and unpaid card bills to calculate net worth. | Mobile |
| **Account transfers** | Record transfers and fees, inspect monthly balances and undo recorded payments. | Mobile |
| **Credit cards** | Track statements, due dates and outstanding amounts. Record partial payments. | Mobile |
| **Subscriptions** | Monitor monthly, quarterly and annual fees, price rises and inactivity based on logged usage. Export due dates as ICS. | Mobile |
| **Cash flow forecast** | Compare 30 or 90 days of card payments and renewals with recorded assets. Find the first shortfall, excluding future income and everyday spending. | Mobile |
| **Currencies and goals** | Track savings and keep a separate CNY, USD, HKD, JPY, EUR and GBP ledger with manual exchange rates. | Mobile |
| **Investments and loans** | Use entered holdings, cost and quotes to estimate gains. Compare fixed-rate loan schedules with early repayment. | Mobile |
| **Family budgeting** | Split shared costs by payer and recalculate after refunds. Share encrypted files with view, entry or budget permissions. | Mobile |

<a id="travel"></a>

### Travel planning and reservations

| Feature | What the assistant can do | Where |
| --- | --- | --- |
| **Rail and air tickets** | Open 12306 or Ctrip searches, check confirmations, departure alerts and conflicts. Buy with the provider. | macOS, Windows |
| **Booking emails** | Extract structured flight, train and hotel reservations from inbox or EML. Opt in by sender to add eligible bookings automatically. | Mobile |
| **Trip records** | Track flights, trains, hotels, transfers and rentals across time zones. Keep a history of changes and cancellations. Export ICS. Local edits leave provider bookings unchanged. | Mobile |
| **Itineraries and hotels** | Plan daily activities, total hotel and activity costs, search Booking.com and set free cancellation reminders. | macOS, Windows |
| **Hotel booking** | Search and recheck eligible hold rates with Amadeus credentials. Confirm before submitting a reservation. | Mobile |
| **Airport transfers** | Quote, book or request cancellation for eligible single-passenger private airport transfers via Amadeus. | Mobile |
| **Rental cars** | Filter Getaround listings in six European cities by class, seats and budget. Monitor changes and log external bookings. | Mobile |
| **Flights and fare alerts** | Track Hong Kong airport board changes and target prices on supported Ryanair routes in euros. | Mobile |
| **Travel kit** | Keep checklists, forecasts, notes and bilingual excerpts of official entry and transit guidance offline. | Mobile |
| **Translation in 8 languages** | Translate text, speech transcripts and images on supported devices with language packs. Compare menu lines side by side. | Mobile |
| **Trip budgets** | Compare transport and room costs by party size. Track actual spending across currencies and outstanding claims. | Mobile |

Amadeus uses a test environment by default. Live submissions can incur charges. Verify prices, traveler details and cancellation terms first.

![The macOS travel planner with a sample Tokyo itinerary, local time zone, hotel budget and departure checklist](docs/travel-en.png)

[↑ Back to features](#features) · [Quick start](#start)

<a id="knowledge"></a>

### Personal memory, knowledge base and monitoring

| Feature | What the assistant can do | Where |
| --- | --- | --- |
| **Long-term memory** | Save preferences, facts and projects. Search, edit and delete records. Resolve conflicting memories on the desktop. | macOS, Windows, mobile |
| **Document search** | Import Word, Excel, PowerPoint, text PDFs and plain text. Review content and grant citation access. Locate passages on the desktop. | macOS, Windows, mobile |
| **Web and Notion** | Import HTTPS pages and shared Notion pages as local snapshots. | Mobile |
| **Office export** | Export record text as DOCX, XLSX, PPTX or PDF. | Mobile |
| **Research alerts** | Track RSS, Atom and static web pages by keyword. Review changed passages, timestamps and source links. | Mobile |
| **Private documents** | Encrypt IDs, policies and contracts. Keep expiry reminders while excluding document text from search. | Mobile |

<a id="life"></a>

### Shopping, household and career

| Feature | What the assistant can do | Where |
| --- | --- | --- |
| **Price comparison** | Group equivalent products and follow price changes on supported public pages with structured offers. | Mobile |
| **Orders and parcels** | Record tracking numbers and delivery updates from email. Attach receipts and log arrival dates. | Mobile |
| **Returns and warranties** | Calculate deadlines from purchase or delivery dates and store terms. Set reminders. | Mobile |
| **Home and vehicle** | Track rent, utilities, internet, insurance, inspections, servicing, parking and charging. Check payment receipts. | Mobile |
| **Family and pets** | Assign chores and pet care using local member labels. Track birthdays and anniversaries. | Mobile |
| **Project planning** | Split a plan into tasks, generate progress reports and flag overdue or clustered deadlines. | Mobile |
| **Client follow-up** | Track each opportunity’s stage, latest conversation and next action. | Mobile |
| **Job search** | Import public Greenhouse roles, match keywords to résumé lines locally, spot gaps and schedule follow-ups. | Mobile |

[↑ Back to features](#features) · [Quick start](#start)

<a id="health"></a>

### Health tracking and family care

| Feature | What the assistant can do | Where |
| --- | --- | --- |
| **Health trends** | Read seven days of steps, sleep and weight from Apple Health or Health Connect with permission. | Mobile |
| **Exercise and nutrition** | Allocate weekly exercise across training days, log meals and schedule water, break and sleep reminders. | Mobile |
| **Care reminders** | Schedule recurring medication and appointment reminders per person. Record actual completion times later if needed. | Mobile |
| **Lab reports** | Extract results and reference ranges from images, text PDFs or TXT. Verify against originals and compare results in matching units. | Mobile |
| **Family records** | Review visits and yearly medical costs, set member passwords and share encrypted summaries with consent. | Mobile |

Health records are for personal tracking. Check readings against the original report and consult a healthcare professional.

<a id="coding"></a>

### Remote AI coding and GitHub

> “Add a regression test for importing the same bank transaction twice. Show me the proposed changes before writing any files.”

| Feature | What the assistant can do | Where |
| --- | --- | --- |
| **Pair computers** | Scan a QR code on a trusted network. Switch between paired machines, projects and drafts. A phone browser can also connect to the host. | Paired macOS / Windows |
| **Project setup** | Create a Node.js starter with tests, build scripts and a local Git repository. | macOS, Windows |
| **AI code changes** | Request changes in a selected project, review diffs line by line and accept or reject writes. | Paired macOS / Windows |
| **Task queue** | Queue up to 10 more tasks per project, inspect logs, cancel pending work and retry failures. | Paired macOS / Windows |
| **Tests and builds** | With host approval, run tests and verify Node.js, Android APK, unsigned iOS or macOS builds and artifact hashes. | Paired macOS / Windows |
| **Undo and recovery** | Review and undo up to 20 recent project writes during a session. After restart, pair again to review, retry or discard interrupted jobs. | macOS, Windows |
| **Web tables to CSV** | Choose a public static page and table number, preview the result and approve saving a CSV to the project. | Paired macOS / Windows |
| **GitHub collaboration** | Use GitHub CLI to create issues, remote branches, draft PRs and review comments from pushed work. Approve each write on the desktop. | Paired macOS / Windows |
| **GitHub Actions** | See the latest 20 runs, monitor up to 8 simultaneously and receive completion alerts on the desktop when allowed. | Paired macOS / Windows |
| **GitHub Pages** | With the workflow configured, preview URL, visibility, branch and commit. Approve deployment and track the run. | Paired macOS / Windows |
| **Headless project server** | Pair with a Node.js host on a private LAN. Approve pairing, tests and builds in the terminal. | Server |

[Project server](desktop/project-server.mjs) · [Pages workflow](desktop/assistant-pages.yml)

<a id="control"></a>

### Web admin, sync and privacy

| Feature | What the assistant can do | Where |
| --- | --- | --- |
| **Model settings** | Connect DeepSeek or an endpoint compatible with OpenAI Chat Completions, test it, configure vision and switch defaults. | macOS, Windows, web |
| **Local web console** | Add mailboxes, renew access, remove connections, inspect jobs, cancel queued work and stop remote access in a short-lived session. | macOS, Windows, web |
| **Ledger lock and backup** | Set a separate password, export encrypted backups and review conflicts before merging or restoring. | Mobile |
| **Device sync** | Verify fingerprints and sync both ways over LAN or exchange encrypted files. Review conflicts, deletions and linked entries. | Mobile |
| **Background ledger sync** | Merge independent entries with a listening LAN peer when the OS permits. Password-locked ledgers require manual sync. | Mobile |
| **Version history** | Keep the latest 7 versions each of the agenda and ledger. Preview before restoring and inspect recovery history. | Mobile |

**Beta · Languages.** The desktop app and web console default to English and also support Simplified Chinese, Japanese and Spanish. The Flutter app and some system messages are primarily in Chinese.

[↑ Back to features](#features) · [Quick start](#start)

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

### Desktop agent · macOS and Windows

Use Node.js 24.2 or newer and pnpm 10.28.2. macOS builds the Swift helper with Xcode Command Line Tools. Windows uses the native PowerShell adapter for speech, screenshots, window control and Outlook calendar access.

```sh
pnpm install --frozen-lockfile
pnpm start
```

Create release artifacts with the platform-specific commands below. Run the Windows commands on Windows or let the Windows GitHub Actions workflow build the signed-by-your-organization-ready installer.

```sh
pnpm run package              # macOS DMG
pnpm run package:win          # Windows x64 NSIS installer
pnpm run package:win:portable # Windows x64 portable EXE
```

1. Open **Settings → Model services → Add model**.
2. Enter the provider's base URL, model ID and API key if required. The default example is `https://api.deepseek.com` with `deepseek-chat`. The client appends `/chat/completions`.
3. Under **Settings → Local web console**, choose **Open local console** to manage mail accounts, models and remote sessions. The browser uses a short-lived session on this desktop.

**First agent task.** Choose a folder of sample files when prompted. Try “List the files in this folder, group them by project and suggest a folder structure. Leave the files untouched.” You can inspect the [available tools](desktop/tools.mjs) and disable individual tools under **Skills**.

## Windows support

The Windows desktop client is a first-class Electron build. It supports DSH/local-model sessions, file and image analysis, PowerShell speech and dictation, screenshots, window inspection, keyboard and mouse control, system tray, startup launch, global shortcuts, notifications, Outlook calendar access, remote pairing from the Flutter app, AI coding, tests, builds and GitHub workflows. The installer supports NSIS and portable EXE outputs and the app checks GitHub Releases for updates.

Windows-specific boundaries are explicit. Apple Mail and Apple Calendar automation remain macOS-only. Outlook calendar access requires the Outlook desktop profile. Flutter Windows uses the local SQLite database and Windows notifications, while mobile-only health integrations and mobile background mail scheduling remain limited to their supported operating systems.

## Data and permissions

- Model requests can include selected documents, email excerpts and project files. Check the provider and review content before sending.
- Keep the admin page and pairing codes private. Pair only on a trusted network. Build scripts run with your computer account's permissions.
- OAuth integrations need provider configuration. Background refresh depends on OS scheduling. Live bookings, delivery and hardware behavior still need provider and device testing. Check the [verification notes](docs/development-plan.md) before relying on them.

## Development

[Desktop services](desktop/) · [React UI](src/) · [DSH runtime](runtime/) · [Flutter app](mobile/lib/) · [Tests](tests/). Run these checks from the repository root after installing the desktop dependencies. On Windows, use PowerShell or the Windows GitHub Actions workflow for the Windows build.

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
