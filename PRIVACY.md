# TranscribeBar プライバシーポリシー

対象は macOS 版 v1.12.0 です。TranscribeBar はアカウントを必要とせず、会議の内容を開発者に送信したり、モデルの学習に使ったりする機能を持ちません。

## 収録する前に

会議の参加者に、記録する目的、保存先、共有する範囲を伝え、同意を得てください。PC音声には会議以外の通話や通知も入ります。対面では「マイク」を選ぶと、PC音声の取り込みを避けられます。

## Macに残るもの

| データ | 用途と保存 |
| --- | --- |
| マイク、PC音声、読み込んだ音声 | 音量確認、文字起こし、任意の話者推定に使います。アプリは音声や画面映像をファイルに記録しません。読み込んだ元ファイルは残ります。 |
| 話者推定 | 音声の特徴を処理中に比較します。推定した話者ラベルや手入力した名前は会議履歴に残ります。 |
| 会議履歴 | 会議名、発言、編集前の原文、日時、翻訳、メモ、分類、要約、会議ごとの質問と回答などを検索・再表示・復元のため保存します。複数会議を横断する質問と回答は履歴に保存しません。 |
| 設定 | 辞書、字幕、入力元の初期値、発話言語、音声認識モデルの選択、AIの設定などをMacのユーザー設定に保存します。 |

履歴は `~/Library/Application Support/JotBaton/meetings.sqlite3` と関連ファイルに保存します。アプリ独自の暗号化や自動消去期限はありません。Macのアカウント、ディスク、バックアップのアクセスを管理してください。

会議を削除するには、履歴から会議を選び、右上のメニューで「会議を削除」を選びます。保存済みのコピー、別会議に引き継いだ項目、移行前の `meetings.json`、バックアップ、書き出したファイルは別に管理してください。履歴からの削除は記録媒体からの完全消去を保証しません。アプリ本体を削除しても履歴や設定は残ります。

## 通信が発生する場面

- 文字起こしと翻訳はMac上で処理します。Appleの言語モデルなどの準備にはOSによるダウンロードが必要な場合があります。
- 要約、タイトル作成、質問への回答にはAppleの端末内モデルか、同じMacのOllamaを使います。Ollamaを選んだ場合、質問や対象の発言などが `127.0.0.1:11434` のプロセスに渡ります。クラウド無効を確認できるローカルモデルのみを対象とします。ご自身で起動する場合は、信頼できる実行環境とログ設定を確認してください。
- 任意の話者モデルと Whisper Large v3 Turbo はHugging Face、Ollama本体はGitHub、追加のAIモデルはOllama経由で取得します。取得先や配信事業者にはIPアドレスや要求ファイルなどが伝わります。これらの取得リクエストに会議の内容を含めません。
- 「外部AI用にコピー…」は内容を確認し、コピーまたはファイル保存する機能です。貼り付けや共有の前に、氏名・連絡先・機密情報が残っていないか確認してください。通常のコピー・保存にはマスキングが適用されません。

クリップボードの同期、クラウドフォルダ、共有先のサービス、画面共有やスクリーンショットを通じて内容が外部に伝わる場合があります。字幕やミニパネルが共有画面に映らない保証はありません。

一般的な問い合わせは[プロジェクトのIssues](https://github.com/nightyknite/TranscribeBar/issues)へ、機密情報を含めずにお寄せください。脆弱性については [SECURITY.md](SECURITY.md) を参照してください。

## English

**TranscribeBar privacy policy for macOS v1.12.0**

TranscribeBar needs no account. The app has no feature that submits meeting content to its developer or trains models on that content.

Before recording, explain the purpose, storage location and intended audience to participants and obtain their consent. System audio can include other calls and notifications. Choose Mic for in-person conversations.

### Local processing and storage

The app uses microphone input, system audio or imported audio for level checks, speech recognition and optional speaker estimation. It does not save audio or screen video files. Imported files remain where you put them. Voice features are compared in memory. Estimated labels and edited names can remain in your history.

Meeting titles, timestamps, transcripts, original text before edits, translations, notes, categories, summaries and meeting-specific chats are saved for review, search and recovery. Cross-meeting questions and answers are not saved in history. Preferences include dictionary rules, captions, default input, spoken language, recognition model and AI settings.

History is stored in `~/Library/Application Support/JotBaton/meetings.sqlite3` and related files. There is no additional app-level encryption or automatic expiry. Protect your account, disk and backups. To delete a meeting, select it in History and choose Delete meeting in the top-right menu. Exports, tasks copied to other meetings, backups and legacy `meetings.json` files must be managed separately. Deletion does not guarantee secure erasure. Removing the app leaves history and preferences behind.

### Network access and sharing

- Speech recognition and translation run on the Mac. macOS may download language resources.
- Summaries, titles and answers use an on-device Apple model or a local Ollama process at `127.0.0.1:11434`. Ollama receives relevant excerpts and questions. The app checks for local models and disabled cloud access. Review the software and logging settings of any server you run.
- Optional downloads include speaker models and Whisper Large v3 Turbo from Hugging Face, Ollama from GitHub and AI models through Ollama. Hosts and delivery services can receive the requested file name and your IP address. Download requests do not include meeting content.
- Copy for AI creates a local preview for copying or saving. Check names, contact details and confidential material before sharing. Regular copies and exports do not apply masking. Clipboard sync, cloud folders, sharing services, screenshots and screen sharing may expose content, including captions.

Use [Issues](https://github.com/nightyknite/TranscribeBar/issues) for general questions without private information. For security concerns see [SECURITY.md](SECURITY.md#english).
