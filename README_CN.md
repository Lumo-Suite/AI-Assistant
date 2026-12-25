<h1 align="center">AI Assistant</h1>

<p align="center"><strong>开源个人 AI 助理，支持 macOS、iOS 和 Android</strong></p>

<p align="center"><a href="README.md">English</a> · <strong>简体中文</strong> · <a href="README_JA.md">日本語</a> · <a href="README_ES.md">Español</a></p>

<p align="center"><a href="https://fnzero.dev">官网</a> · <a href="https://t.me/open_fnzero">Telegram</a> · <a href="https://discord.gg/jgQagg72ws">Discord</a></p>

<p align="center">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-07785C"></a>
  <a href="desktop/"><img alt="Electron" src="https://img.shields.io/badge/macOS-Electron-243447?logo=electron"></a>
  <a href="mobile/"><img alt="Flutter" src="https://img.shields.io/badge/iOS%20%2B%20Android-Flutter-175EA8?logo=flutter"></a>
  <a href="runtime/"><img alt="DeepSeek DSH" src="https://img.shields.io/badge/runtime-DeepSeek%20DSH-405BC4"></a>
</p>

**离开工位后，用手机把失败的测试交给 Mac 排查。** 在手机上查看逐行改动，决定是否写入文件，在 Mac 上批准运行测试，回到手机查看结果。日常生活里，同一个助理能从航班邮件整理行程，找出疑似重复扣款，还能算出未来哪一天余额可能不够。

AI Assistant 将运行 **DeepSeek DSH** 的本地优先桌面智能体与 **Flutter 移动端**结合。手机可以独立管理账本、邮件和旅行，配对 Mac 后还能远程编程、协作处理 GitHub 项目。

[快速开始](#start) · [远程编程](#coding) · [个人财务](#finance) · [工作流自动化](#automation) · [旅行规划](#travel) · [移动端指南](mobile/README.md) · [反馈问题](https://github.com/Lumo-Suite/AI-Assistant/issues)

<a id="coding"></a>

## 远程 AI 编程与 GitHub Actions

> “给账单导入加一个回归测试，覆盖同一笔银行流水重复导入的情况。写入前先让我看改动。”

1. **选定项目。** 在 Mac 的「远程工作」里选择可信仓库，用手机扫码配对。也可以直接创建带示例测试的 Node.js 项目。
2. **审查代码。** 用手机排队提交任务，逐行查看文件差异，批准或拒绝写入。测试和构建命令在 Mac 上单独确认，日志和结果可以在手机上查看。
3. **协作交付。** 接入 GitHub CLI 后，可以创建 Issue 和远端分支，基于已推送的分支发起草稿 PR，提交审查评论并监控 Actions 运行。每次写入 GitHub 都需要在 Mac 上确认。

没有桌面环境的机器也能在可信局域网内运行[独立 Node.js 项目服务器](desktop/project-server.mjs)，支持编辑、测试和构建。GitHub 协作功能由 Mac 应用提供。

<a id="finance"></a>

## 个人财务、截图记账与现金流预测

**下个还款日，账户里的钱够吗？** 移动端根据待还信用卡账单和订阅续费，预测未来 **30 天或 90 天**的余额变化。你可以直接查看第一次出现缺口的日期和相关扣款明细。

| 你要做的事 | 移动端如何处理 |
| --- | --- |
| 账单导入 | 在设备上用 OCR 识别支付截图，导入 CSV、Excel（.xlsx）和带文字层的 PDF 银行账单，也可以通过 IMAP 后台收取邮件账单。 |
| 对账与报销 | 并排核对疑似重复流水，把 PDF 或 XML 电子发票关联到原支出，跟踪退款、审批和报销回款。 |
| 财务规划 | 发现订阅涨价，跟踪储蓄目标和投资持仓，比较贷款还款方案。 |
| 多设备同步 | 通过局域网交换加密账本增量，遇到金额冲突或删除操作时由你核对确认。 |

**不用模型密钥就能试。** 导入[示例 CSV](mobile/examples/账单示例.csv)，两笔 28.50 元的午餐只保留一笔，再确认 3 元地铁支出和 100 元兼职收入。三笔流水合计应让余额**增加 68.50 元**。还可以试试 [Excel、PDF 账单和电子发票](mobile/examples/)。

<a id="automation"></a>

## 邮件管理、日历与工作流自动化

晨间简报汇总今天的会议、重要邮件、近期还款和出行安排。移动端[自动化规则](mobile/lib/workflows.dart)支持 **12 类触发条件**，包括收到航班确认邮件、护照即将到期和项目构建失败。启用前可以预览规则会生成哪些待办。

| 场景 | 可用的工具和操作 |
| --- | --- |
| 统一收件箱 | 连接 Gmail、Outlook 或自定义 IMAP 邮箱，区分「待我回复」和「等待对方」，起草回复并设置跟进期限。 |
| 会议管理 | 检查 Google Calendar 或 Microsoft 365 日程冲突，提取行动项，核对纪要后通过 Webhook 分享到 Slack、Teams、飞书、钉钉或企业微信。 |
| 个人知识库 | 在手机上导入授权的 Notion 页面，在 Mac 上检索本地 Office 文档，逐份决定哪些资料可以让助理引用。 |
| 信息监测 | 按关键词跟踪 RSS、Atom 和静态网页，查看新增或改写的段落，点击回到原文。 |

<a id="travel"></a>

## 从预订邮件到旅行计划

从支持的确认邮件中提取航班和酒店信息，核对当地时间，按预算安排每天的活动，在免费取消截止前收到提醒。出国前还可以用手机保存官方入境和过境指南，落地后离线查阅。

![macOS 旅行页，展示东京行程、当地时区、住宿预算和出境准备清单](docs/travel-zh-CN.png)

## 桌面智能体、浏览器自动化与 MCP

[macOS 智能体](runtime/assistant.mjs)可以整理指定目录下的文件，在独立的 Chrome 会话中填写表单，操作 Mac 应用并定时执行任务。通过[工具设置](src/panels.tsx)导入本地技能或接入 **MCP（模型上下文协议）** 服务。模型可选兼容 OpenAI Chat Completions 的接口。本机网页管理页可以管理模型、邮箱和远程会话。

**测试版与界面语言。** 桌面端和网页管理页默认英文，右上角可切换简体中文、日语或西班牙语。Flutter 移动端和部分系统提示仍以中文为主。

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

在手机的「财务」页打开右上角的导入菜单，从设备文件选择器中选择[示例 CSV](mobile/examples/账单示例.csv)。

### 桌面助理 · macOS

使用 Node.js 24.2 或以上版本、pnpm 10.28.2 和带 Swift 的 Xcode 命令行工具。构建过程会编译原生 macOS 辅助程序。

```sh
pnpm install --frozen-lockfile
pnpm start
```

1. 打开「设置 → 模型服务 → 添加模型」。
2. 填写服务地址、模型名称和服务商要求的 API 密钥。默认示例为 `https://api.deepseek.com` 和 `deepseek-chat`，客户端会追加 `/chat/completions`。
3. 选择「设置 → 本机网页管理 → 打开本机管理页」，管理邮箱、模型和远程会话。浏览器通过这台 Mac 上的短时会话访问。

**试试第一个智能体任务。** 在对话框输入「列出目录里的文件，按项目分组，给我一份整理方案，先不要移动文件」，按提示选择示例文件夹。你可以查看[工具清单](desktop/tools.mjs)，也可以在「技能」中逐项关闭工具。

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
node tests/check-languages.mjs
cd mobile
flutter pub get
flutter analyze
flutter test
```

提交问题时请附平台、复现步骤和预期结果。请使用模拟数据，避免在 Issue 和 PR 中包含 API 密钥、个人资料或配对链接。

## 许可证

项目代码采用 [MIT 许可证](LICENSE)。内置 Noto Sans SC 字体遵循 [SIL 开放字体许可证](mobile/assets/office/OFL.txt)。其他依赖保留各自的许可证。
