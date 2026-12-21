<h1 align="center">AI Assistant</h1>

<p align="center"><strong>macOS・iOS・Android で使えるローカルファーストのパーソナル AI アシスタント</strong></p>

<p align="center"><a href="README.md">English</a> · <a href="README_CN.md">简体中文</a> · <strong>日本語</strong> · <a href="README_ES.md">Español</a></p>

<p align="center"><a href="https://fnzero.dev">公式サイト</a> · <a href="https://t.me/open_fnzero">Telegram</a> · <a href="https://discord.gg/jgQagg72ws">Discord</a></p>

<p align="center">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-07785C"></a>
  <a href="desktop/"><img alt="Electron" src="https://img.shields.io/badge/macOS-Electron-243447?logo=electron"></a>
  <a href="mobile/"><img alt="Flutter" src="https://img.shields.io/badge/iOS%20%2B%20Android-Flutter-175EA8?logo=flutter"></a>
  <a href="runtime/"><img alt="DeepSeek DSH" src="https://img.shields.io/badge/runtime-DeepSeek%20DSH-405BC4"></a>
</p>

予約メールから旅程を作り、銀行明細を確認して家計簿に記録し、スマートフォンからペアリング済みの Mac に開発作業を依頼できます。**Electron デスクトップ版**は DeepSeek DSH エージェントを実行します。**Flutter 版**は単体でも予定や家計を管理できます。

**ベータ版です。** デスクトップ版とローカル管理画面の初期言語は英語です。右上の言語メニューから日本語、簡体字中国語、スペイン語に切り替えられます。Flutter 版と一部のシステムメッセージは中国語です。

[クイックスタート](#start) · [モバイルガイド](mobile/README.md) · [開発計画と検証記録](docs/development-plan.md) · [Issues](https://github.com/Lumo-Suite/AI-Assistant/issues)

![東京への旅行日程、現地時間、宿泊予算、出発前の確認事項を表示した macOS 版](docs/travel-ja.png)

## 主な機能

| 用途 | 使用例 |
| --- | --- |
| メールと予定 | Gmail、Outlook、IMAP の未返信メールを追跡し、Google Calendar や Microsoft 365 の予定の重複を確認します。 |
| 家計簿 | CSV、Excel、テキストを含む PDF 明細、領収書の画像を取り込み、重複や返金、カードの支払いを確認します。 |
| 旅行 | 予約メールからフライトと宿泊情報を抽出し、無料キャンセル期限を管理します。政府の入国案内をオフラインで参照できます。 |
| 会議と文書 | 議事録からタスクを抽出し、共有済みの Notion ページを取り込み、端末の文書を検索します。内容を確認してから Webhook で Slack や Teams に送れます。 |
| リモート開発 | 信頼できるプロジェクトにスマートフォンを接続し、変更内容の確認やビルドの承認、GitHub の Issue、PR、Actions の確認ができます。 |
| 端末間同期 | LAN 経由で暗号化した家計簿の差分を交換し、金額の競合や削除を確認してから反映します。 |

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

**API キーなしで試せます。** [サンプル CSV](mobile/examples/账单示例.csv) を端末から開ける場所に置き、「财务」のインポートメニューで選びます。28.50 元の昼食代が重複しているので片方だけを残し、地下鉄代の 3 元と収入の 100 元を確認します。保存する行だけを確定してください。[その他のサンプル](mobile/examples/)には PDF 明細や電子請求書があります。

### デスクトップ版 · macOS

Node.js 24.2 以降、pnpm 10.28.2、Swift を含む Xcode Command Line Tools が必要です。ビルド時に macOS 用のヘルパーもコンパイルします。

```sh
pnpm install --frozen-lockfile
pnpm start
```

1. 「设置 → 模型服务 → 添加模型」を開きます。
2. ベース URL、モデル名、必要に応じて API キーを入力します。初期値は `https://api.deepseek.com` と `deepseek-chat` です。末尾に `/chat/completions` が自動で追加されます。
3. メールとプロジェクトは「本机网页管理 → 打开本机管理页」で設定します。この Mac のブラウザで短時間だけ有効なセッションを使います。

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
cd mobile
flutter pub get
flutter analyze
flutter test
```

不具合の報告には実行環境、再現手順、期待する結果を記載してください。架空のデータを使い、API キー、個人情報、ペアリングリンクを公開しないでください。

## ライセンス

コードは [MIT ライセンス](LICENSE)、同梱の Noto Sans SC は [SIL Open Font License](mobile/assets/office/OFL.txt) に従います。依存ライブラリにはそれぞれのライセンスが適用されます。
