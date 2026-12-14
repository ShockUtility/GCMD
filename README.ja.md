# GCMD

[English](README.md) | [한국어](README.ko.md) | **日本語**

**GCMD** は、Swift 6 と SwiftUI で構築されたネイティブ macOS メニューバー常駐型の **MCP（Model Context Protocol）Streamable HTTP サーバー**です。

通常の macOS ログインセッション内で動作するため、Gemini デスクトップアプリなどサンドボックス制限下の AI クライアントからでも、ネストされたサンドボックス制限に阻まれることなく Xcode/Swift ビルド、Keychain コード署名、ローカル CLI 実行、macOS アプリ管理を行えます。

## 主な機能

- **内蔵ループバック MCP HTTP サーバー**: `Network.framework`（`NWListener`）を使用し、`127.0.0.1` のみにバインドします（デフォルトポート `38080`、設定で変更可能）。WDA スクリーンショットの保存（`output_mode`: `file` または `both`）を明示的に要求した場合のみ重複しない固有 ID を発行し、`localhost` 専用の `GET /screenshots/<id>.<ext>` で応答します（古い一時ファイルは自動整理）。
- **MCP `2025-06-18` Streamable HTTP 対応**: 標準メタデータ付きの 6 つのツールを提供します。
  - `check_status` — 接続状態、PID、エンドポイント、バージョン、認証状態、フォルダールールの確認（読み取り専用）。
  - `run_project` — macOS プロジェクトのビルド・実行（`./run.sh`、Xcode、SwiftPM）。
  - `run_command` — macOS ログインセッションでの `zsh` コマンド実行（Keychain、Homebrew、Xcode CLI、LaunchServices）。
  - `manage_app` — macOS `.app` バンドルの起動・終了・再起動。
  - `wda_screenshot` — WebDriverAgent から iOS スクリーンショットを取得します（`wda_url`、`output_mode`: `image` / `file` / `both`、デフォルト `image`）。デフォルト（`image`）ではディスク保存せずメモリ上で MCP 画像のみを返し、`file`・`both` 指定時のみ固有 ID で保存（`save_path` 省略時は `FileManager.default.temporaryDirectory`）して `GET /screenshots/<id>.<ext>` URL も返します。
  - `wda_act` — WebDriverAgent 経由で iOS UI 操作をバッチ実行します（`wda_url`、`actions`: `tap`、`swipe`、`type_text`、`wait`）。セッションと論理サイズ（`pt`）の自動キャッシュ、ステップ別所要時間の計測、失敗時の即時中断（Fail-fast）に対応し、座標は論理 `pt` 基準です。デフォルトでは表示中の UI 要約のみを返し（`return_ui_summary: true`、`ui_summary_limit: 40`）、スクリーンショットは節目での確認時（`return_screenshot: true`）または失敗時に取得します。
- **フォルダー単位のアクセス制御**: ディレクトリごとに **読み取り（Read）**・**書き込み（Write）**・**拒否（Deny）** を設定できます（より深いパスが優先）。
- **トークン認証（デフォルトで有効）**: 初回起動時に認証トークンを自動生成し、URL クエリパラメーターまたは HTTP 認証ヘッダーでローカルエンドポイントを保護します（設定でオフにすることも可能）。
- **メニューバー UI とリアルタイム多言語対応**: リアルタイムの実行状態、履歴ログ、一時停止トグル、ログイン時自動起動、**English**（デフォルト）・**한국어**・**日本語**の即時切り替えに対応しています。

## アーキテクチャ

```text
MCP クライアント（例: Gemini デスクトップアプリ）
   ├─ POST http://127.0.0.1:38080/mcp
   └─ GET  http://127.0.0.1:38080/screenshots/<id>.<ext>  （localhost 専用・要求時のみ発行される固有 ID）
        ▼
GCMD.app（macOS メニューバーアプリ · ユーザーログインセッション）
   ├─ メニューバーポップオーバー & 設定画面（ポート、トークン認証、フォルダールール、言語、自動起動）
   └─ MCP ツール: check_status / run_project / run_command / manage_app / wda_screenshot / wda_act
```

## MCP クライアントへの登録

ご利用の MCP クライアントにローカルサーバーのエンドポイントを登録します。

- **デフォルト（トークン認証オン）**: **設定 → 一般・サーバー**から自動生成されたトークン付きのエンドポイント URL をそのままコピーして登録してください。
- **トークン認証をオフにした場合**: `http://127.0.0.1:38080/mcp`
- **WDA スクリーンショット使用例（Gemini アプリ）**: `@GCMD http://<wda-host>:8100 から output_mode both で iPhone 画面をキャプチャして。`
- **WDA バッチ操作使用例（Gemini アプリ）**: `@GCMD http://<wda-host>:8100 で wda_act を使って設定を開いて下へスクロールし、return_screenshot true で画面を見せて。`

![Gemini MCP セットアップガイド](Resources/guide.webp)

## 動作要件

- macOS 15.0 以降
- Xcode 16 以降（Swift 6）
- 任意: `xcodegen`（`project.yml` 編集時）、`xcbeautify`（CLI ビルドログの整形）

## ビルドとデプロイ

- **Xcode**: `open GCMD.xcodeproj` → `⌘R`
- **CLI（`./run.sh`）**:
  - `./run.sh` — Debug ビルドして起動（デフォルト）
  - `./run.sh --release` — Release ビルドして起動
  - `./run.sh --install` — Release ビルド後 `/Applications/GCMD.app` へインストールして起動
  - `./run.sh --clean --install` — DerivedData を削除してクリーンビルド＆インストール
  - `./run.sh --no-bump` — ビルド番号の自動インクリメントをスキップ
  - `./run.sh --no-launch` — ビルド・インストール後に自動起動しない

> `project.yml` を変更した場合は、`xcodegen generate` で `GCMD.xcodeproj` を再生成できます。
