<h1 align="center">AI Assistant</h1>

<p align="center"><strong>macOS・iOS・Android で使えるオープンソースのパーソナル AI エージェント</strong></p>

<p align="center"><a href="README.md">English</a> · <a href="README_CN.md">简体中文</a> · <strong>日本語</strong> · <a href="README_ES.md">Español</a></p>

<p align="center"><a href="https://fnzero.dev">公式サイト</a> · <a href="https://t.me/open_fnzero">Telegram</a> · <a href="https://discord.gg/jgQagg72ws">Discord</a></p>

<p align="center">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-07785C"></a>
  <a href="desktop/"><img alt="Electron" src="https://img.shields.io/badge/macOS-Electron-243447?logo=electron"></a>
  <a href="mobile/"><img alt="Flutter" src="https://img.shields.io/badge/iOS%20%2B%20Android-Flutter-175EA8?logo=flutter"></a>
  <a href="runtime/"><img alt="DeepSeek DSH" src="https://img.shields.io/badge/runtime-DeepSeek%20DSH-405BC4"></a>
</p>

**外出先からスマートフォンで Mac にテストの修正を依頼。** ファイルに書き込む前に差分を確認し、Mac でテストの実行を承認すると、結果をスマートフォンで確認できます。フライトの予約メールから旅程を作成したり、二重請求の可能性や口座残高が不足しそうな日を調べたりすることもできます。

AI Assistant は **DeepSeek DSH** を搭載したローカルファーストのデスクトップエージェントと **Flutter アプリ**を組み合わせています。家計、メール、旅行はスマートフォン単体で管理でき、Mac とペアリングするとリモート開発や GitHub での共同作業が可能になります。

[クイックスタート](#start) · [リモート開発](#coding) · [家計管理](#finance) · [自動化](#automation) · [旅行](#travel) · [モバイルガイド](mobile/README.md) · [Issues](https://github.com/Lumo-Suite/AI-Assistant/issues)

<a id="coding"></a>

## AI によるリモート開発と GitHub Actions

> 「同じ銀行明細を二度取り込んだ場合の回帰テストを追加して。書き込む前に差分を見せてください」

1. **プロジェクトを選択。** Mac の「リモート作業」で信頼できるリポジトリを選び、スマートフォンで QR コードを読み取ります。テスト付きの Node.js プロジェクトを新規作成することもできます。
2. **変更を確認。** タスクをキューに追加し、ファイルごとに差分を見て書き込みを承認または拒否します。テストとビルドのコマンドは Mac で承認し、ログと結果はスマートフォンで確認できます。
3. **GitHub で共同作業。** GitHub CLI と連携して Issue やリモートブランチを作成し、プッシュ済みのブランチからドラフト PR を開けます。レビューコメントの投稿や Actions の実行監視にも対応。GitHub への書き込みは毎回 Mac で承認します。

信頼できる LAN 内なら、デスクトップ環境のないマシンでも[スタンドアロンの Node.js プロジェクトサーバー](desktop/project-server.mjs)で編集、テスト、ビルドができます。GitHub 連携には Mac アプリを使います。

<a id="finance"></a>

## 家計簿、スクリーンショットの OCR と資金繰り予測

**次のカード引き落とし日に残高は足りますか？** モバイル版はカードの支払いとサブスクリプションの更新予定から、今後 **30 日間または 90 日間**の残高を予測します。最初に不足する日と、その前後の支出を確認できます。

| 目的 | モバイル版でできること |
| --- | --- |
| 明細の取り込み | 決済画面を端末上で文字認識。CSV、Excel（.xlsx）、テキストを含む PDF 明細の取り込みや IMAP による請求メールのバックグラウンド取得に対応します。 |
| 照合と経費精算 | 重複候補を比較し、PDF や XML の請求書を既存の支出に関連付け、返金や精算の進捗を記録します。 |
| 資金計画 | サブスクリプションの値上げに気づき、貯蓄目標や保有資産を管理し、ローン返済計画を比較できます。 |
| 端末間同期 | LAN 経由で暗号化した家計簿の差分を交換し、金額の競合や削除を確認してから反映します。 |

**モデルの API キーなしで試せます。** [サンプル CSV](mobile/examples/账单示例.csv) を取り込み、28.50 元の昼食代を 1 件だけ残して地下鉄代と収入を確定すると、3 件の合計で残高が **68.50 元増えます**。[Excel、PDF 明細、請求書のサンプル](mobile/examples/)もあります。

<a id="automation"></a>

## メール、カレンダーとワークフローの自動化

朝のブリーフィングで会議、重要なメール、支払い、旅行の予定をまとめて確認できます。モバイル版の[自動化ルール](mobile/lib/workflows.dart)には、航空券の予約メール、パスポートの有効期限、ビルド失敗など **12 種類のトリガー**があります。有効にする前に作成されるタスクを確認できます。

| 用途 | 連携先と操作 |
| --- | --- |
| 統合受信トレイ | Gmail、Outlook、独自の IMAP に接続。自分の返信が必要なメールと相手の返信待ちを区別し、下書きと期限を管理します。 |
| 会議 | Google カレンダーや Microsoft 365 で予定の重複を確認。議事録からタスクを抽出し、内容を確認してから Slack や Microsoft Teams に Webhook で共有できます。 |
| 個人用ナレッジベース | スマートフォンに共有済みの Notion ページを取り込めます。Mac ではローカルの Office 文書を検索し、引用を許可する文書を選べます。 |
| Web の更新チェック | RSS、Atom、静的ページをキーワードで追跡し、変更された段落と原文を確認できます。 |

<a id="travel"></a>

## 予約メールから作る旅行プラン

対応形式の予約メールからフライトと宿泊情報を抽出します。現地時間を確認し、予算に合わせて日程を組み、無料キャンセル期限の前に通知を設定できます。スマートフォンに入国や乗り継ぎに関する公式情報を保存しておけば、オフラインでも参照できます。

![東京への旅行日程、現地時間、宿泊予算、出発前の確認事項を表示した macOS 版](docs/travel-ja.png)

## デスクトップ AI、ブラウザ操作と MCP

[macOS エージェント](runtime/assistant.mjs)は指定フォルダーのファイル整理、独立した Chrome セッションでのフォーム入力、Mac アプリの操作、タスクの定期実行に対応。[ツール設定](src/panels.tsx)からローカルスキルを取り込み、**Model Context Protocol（MCP）** サーバーに接続できます。モデルは OpenAI Chat Completions 互換の API を選択できます。ローカル管理画面でモデル、メールアカウント、リモート接続を管理できます。

**ベータ版の対応言語。** デスクトップ版とローカル管理画面の初期言語は英語です。右上のメニューで日本語、簡体字中国語、スペイン語に切り替えられます。Flutter 版と一部のシステムメッセージは主に中国語です。

<a id="start"></a>

## クイックスタート

リポジトリを一度クローンし、使いたいクライアントを選びます。各手順はリポジトリのルートから始めてください。

```sh
git clone https://github.com/Lumo-Suite/AI-Assistant.git
cd AI-Assistant
```

### Flutter 版 · iOS と Android

Flutter 3.47.1 と Dart 3.13.1 を使います。Android SDK と JDK 21 で Android エミュレータを起動するか、macOS の Xcode で iOS シミュレータを起動します。

```sh
cd mobile
flutter pub get
flutter devices
flutter run
```

スマートフォンの「财务」画面右上のインポートメニューから、端末に保存した[サンプル CSV](mobile/examples/账单示例.csv) を選びます。

### デスクトップ版 · macOS

Node.js 24.2 以降、pnpm 10.28.2、Swift を含む Xcode Command Line Tools が必要です。ビルド時に macOS 用のヘルパーもコンパイルします。

```sh
pnpm install --frozen-lockfile
pnpm start
```

1. 「設定 → モデルサービス → モデルを追加」を開きます。
2. ベース URL、モデル名、必要に応じて API キーを入力します。初期値は `https://api.deepseek.com` と `deepseek-chat` です。末尾に `/chat/completions` が自動で追加されます。
3. 「設定 → ローカル管理画面 → 管理画面を開く」からメール、モデル、リモート接続を管理します。この Mac のブラウザで短時間だけ有効なセッションを使います。

**最初のタスク。** 「フォルダー内のファイルをプロジェクト別に一覧にし、整理方法を提案してください。ファイルは変更しないでください」と入力し、案内に従ってサンプルのフォルダーを選びます。[ツール一覧](desktop/tools.mjs)を確認し、「スキル」で個別に無効にできます。

## データと権限

- 選択した文書、メールの抜粋、プロジェクトのファイルがモデルに送信される場合があります。送信先と内容を確認してください。
- 管理画面の URL とペアリングコードは公開しないでください。信頼できるネットワークでのみ接続してください。ビルドスクリプトは現在のユーザーの権限で実行されます。
- OAuth の設定は各サービスで必要です。バックグラウンド更新の時刻は OS が決めます。実際の予約、配信、実機での動作には未検証の項目があります。[検証記録](docs/development-plan.md)をご確認ください。

## 開発とテスト

[デスクトップ](desktop/) · [React UI](src/) · [DSH](runtime/) · [Flutter](mobile/lib/) · [テスト](tests/)。macOS でデスクトップ版の依存関係をインストールし、ルートから実行します。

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

不具合の報告には実行環境、再現手順、期待する結果を記載してください。架空のデータを使い、API キー、個人情報、ペアリングリンクを公開しないでください。

## ライセンス

コードは [MIT ライセンス](LICENSE)、同梱の Noto Sans SC は [SIL Open Font License](mobile/assets/office/OFL.txt) に従います。依存ライブラリにはそれぞれのライセンスが適用されます。
