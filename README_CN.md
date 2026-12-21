<h1 align="center">AI Assistant</h1>

<p align="center"><strong>面向 macOS、iOS 和 Android 的本地优先个人 AI 助理</strong></p>

<p align="center"><a href="README.md">English</a> · <strong>简体中文</strong> · <a href="README_JA.md">日本語</a> · <a href="README_ES.md">Español</a></p>

<p align="center"><a href="https://fnzero.dev">官网</a> · <a href="https://t.me/open_fnzero">Telegram</a> · <a href="https://discord.gg/jgQagg72ws">Discord</a></p>

<p align="center">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-07785C"></a>
  <a href="desktop/"><img alt="Electron" src="https://img.shields.io/badge/macOS-Electron-243447?logo=electron"></a>
  <a href="mobile/"><img alt="Flutter" src="https://img.shields.io/badge/iOS%20%2B%20Android-Flutter-175EA8?logo=flutter"></a>
  <a href="runtime/"><img alt="DeepSeek DSH" src="https://img.shields.io/badge/runtime-DeepSeek%20DSH-405BC4"></a>
</p>

从预订邮件整理行程，在入账前核对银行流水，或用手机把编程任务交给已配对的 Mac。**Electron 桌面端**运行 DeepSeek DSH 智能体。**Flutter 客户端**可以独立管理日程和个人财务。

**目前为测试版。** 桌面端和本机网页管理页默认使用英文。点击右上角的语言菜单，可切换到简体中文、日语或西班牙语。Flutter 移动端和部分系统提示仍以中文为主。

[快速开始](#start) · [移动端指南](mobile/README.md) · [路线图与验收记录](docs/development-plan.md) · [Issues](https://github.com/Lumo-Suite/AI-Assistant/issues)

![macOS 旅行页，展示东京行程、当地时区、住宿预算和出境准备清单](docs/travel-zh-CN.png)

## 使用场景

| 场景 | 可以做什么 |
| --- | --- |
| 邮件和日历 | 连接 Gmail、Outlook 或 IMAP 邮箱，跟踪未回复邮件，检查 Google Calendar 和 Microsoft 365 的会议冲突。 |
| 个人财务 | 导入 CSV、Excel、带文字层的 PDF 账单和票据图片，核对重复流水、退款和信用卡还款。 |
| 旅行规划 | 从邮件提取航班和酒店信息，跟踪免费取消期限，离线保存官方入境指南。 |
| 会议和文档 | 提取行动项，导入已授权的 Notion 页面，检索本机文档。核对纪要后通过 Webhook 分享到 Slack 或 Teams。 |
| 远程编程 | 为可信项目配对手机，核对文件改动并批准构建。查看 GitHub Issue、PR 和 Actions 运行记录。 |
| 设备同步 | 在局域网交换加密账本增量。金额冲突和删除操作需核对后确认。 |

<a id="start"></a>

## 快速开始

克隆一次仓库，然后任选一个客户端。以下各组命令均从仓库根目录开始执行。

```sh
git clone https://github.com/Lumo-Suite/AI-Assistant.git
cd AI-Assistant
```

### Flutter 客户端 · iOS 和 Android

使用 Flutter 3.47.1 和 Dart 3.13.1。Android 需要 Android SDK、JDK 21 和模拟器。iOS 需要在 macOS 上通过 Xcode 启动模拟器。

```sh
cd mobile
flutter pub get
flutter devices
flutter run
```

**无需 API 密钥即可试用。** 将[示例账单](mobile/examples/账单示例.csv)放到设备文件选择器可访问的位置。在「财务」右上角打开导入菜单，选中 CSV，核对两笔 28.50 元午餐，保留一笔，再核对 3 元地铁支出和 100 元兼职收入。只确认想保存的流水。[更多示例](mobile/examples/)包含 PDF 银行流水和电子发票。

### 桌面助理 · macOS

使用 Node.js 24.2 或以上版本、pnpm 10.28.2 和带 Swift 的 Xcode 命令行工具。构建过程会编译原生 macOS 辅助程序。

```sh
pnpm install --frozen-lockfile
pnpm start
```

1. 打开「设置 → 模型服务 → 添加模型」。
2. 填写服务地址、模型名称和服务商要求的 API 密钥。默认示例为 `https://api.deepseek.com` 和 `deepseek-chat`，客户端会追加 `/chat/completions`。
3. 配置邮箱和项目时，选择「本机网页管理 → 打开本机管理页」。管理页通过这台 Mac 上的短时会话访问。

## 数据与权限

- 模型请求可能包含选中的文档、邮件摘录和项目文件。发送前请核对服务商与内容。
- 请勿公开管理页地址或配对码。仅在可信网络中配对，构建脚本会以电脑当前用户的权限执行。
- OAuth 接入需要在服务商侧配置。后台刷新时间由操作系统调度。真实预订、消息投递和设备行为仍需进一步验收，详见[验收记录](docs/development-plan.md)。

## 开发与测试

[桌面服务](desktop/) · [React 界面](src/) · [DSH 运行时](runtime/) · [Flutter 应用](mobile/lib/) · [测试](tests/)。在 macOS 安装桌面依赖后，从仓库根目录执行以下检查。

```sh
pnpm test
pnpm build
pnpm test:admin
cd mobile
flutter pub get
flutter analyze
flutter test
```

提交问题时请附平台、复现步骤和预期结果。请使用模拟数据，避免在 Issue 和 PR 中包含 API 密钥、个人资料或配对链接。

## 许可证

项目代码采用 [MIT 许可证](LICENSE)。内置 Noto Sans SC 字体遵循 [SIL 开放字体许可证](mobile/assets/office/OFL.txt)。其他依赖保留各自的许可证。
