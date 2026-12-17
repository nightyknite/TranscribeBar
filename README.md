# TranscribeBar

TranscribeBar は、マイクや PC の音声を小さな操作バーからリアルタイムで文字起こしできる Apple Silicon 搭載 Mac 用のアプリです。macOS 26 以降と Swift 6.3 で開発しています。

![TranscribeBar のミニ操作パネル](docs/mini.png)

会議に Bot を参加させず、マイク、PC 音声、または両方を記録できます。半透明の字幕を表示し、終了後は Markdown、TXT、JSON、SRT に書き出せます。

ソースからのビルドには macOS 26 SDK と Swift コンパイラが必要です。以下のコマンドはリポジトリのルートで実行してください。

## 起動

```sh
bash build.sh
open build/0.3/TranscribeBar.app
```

旧版（JotBaton）と保存先を共有します。旧版で収録を終了し、アプリを終了してから更新版を開きます。

1. サンプルの「決定事項」をクリックすると元の発言に移動します。発言右上のメニューで分類や本文を変更できます。
2. 参加者の同意を得て「新しい会議」を開きます。対面はマイク、オンラインはマイクとPC音声を選びます。PC音声は他アプリの再生音も含むため、通知を切り、イヤホンの使用を推奨します。Botや会議URLは不要です。
3. マイク利用時はマイク、PC音声利用時は画面とシステムオーディオの収録権限を許可します。言語ごとに音声認識モデルの取得が必要です。翻訳にはあらかじめシステム設定で両言語をダウンロードしてください。
4. 収録中の「字幕」でフローティング表示を切り替えます。訳文は発言確定後に生成されます。字幕やアプリが画面共有・スクリーンショットに映る可能性があります。
5. 「収録を終了」を押して確定を待ちます。未完了のアクションがある会議を選び「新しい会議」で宿題にチェックを入れると、次回にコピーされます。引き継いだ項目には「引き継ぎ元の発言を見る」が表示されます。元会議を削除すると参照できません。完了状態は別々に管理します。サンプルは引き継ぎ対象外です。

## 小さい画面で収録する

サイドバーの「ミニ操作パネル」または ⇧⌘M でメイン画面を最小化します。発話言語、入力、字幕の有無を選び「開始」を押します。右上の矢印で通常表示に戻れます。「終了」を押すと最後の発言を確定して通常画面に戻ります。翻訳先や宿題の引き継ぎは「新しい会議」から設定してからミニ表示にできます。

| 用途 | 入力 | 確認すること |
| --- | --- | --- |
| 対面・自分の声 | マイク | 話したときにマイクのメーターが動く |
| YouTube・講義動画 | PC音声 | 動画を再生するとスピーカーのメーターが動く。ほかのアプリの再生音も対象 |
| オンライン会議 | 両方 | イヤホンを使い、自分と相手の声で別々のメーターが動く |

字幕は別の半透明ウィンドウに表示します。スライダーで背景の濃さを20〜100%に、「あ」のボタンで文字サイズを調整できます。プレビューはサンプル会議から開けます。字幕を閉じても収録は続きます。

## ファイルに保存する

右上の「書き出す」で保存先を選びます。収録中は確定した内容までが対象です。要約や翻訳も必要な場合は処理終了後に議事録を保存します。

| 出力 | 内容 |
| --- | --- |
| 他のAIに要約を依頼（-AI.md） | 要約依頼と発言番号、時刻、入力元、原文。決定・提案の区別と担当・期限・根拠を求めます |
| 議事録（.md） | 会議名、日時、要約、分類、メモ、引き継ぎ、原文、訳文 |
| TXT | 時刻と入力元付きの原文 |
| JSON | 発言番号、開始秒、終了秒（取得時）、入力元、原文の配列 |
| SRT | 時刻付き原文字幕。同じ開始時刻はまとめ、終了時刻のない旧データは次の発言または最大4秒で補います |

「AI用の依頼文と原文をコピー」も利用できます。AI用ファイルには手入力のメモ、引き継ぎ、チャット、既存の要約、翻訳を含めません。発言自体に含まれる個人情報は残ります。外部AIに渡す前に内容を確認してください。

## 録音ファイルから試す

「録音を読み込む」で音声ファイルを選び、発話言語を指定して「文字起こしを開始」を押します。マイクと画面収録の権限は使いません。テスト用の日本語音声は下記「確認」の say コマンドで生成できます。「ここまでで中断」を押すと確定した発言までを保存します。対応形式は AVAudioFile で読める音声に限ります。

## 使用技術

| 機能 | 処理 |
| --- | --- |
| 音声取得 | 対面は AVAudioEngine、PC音声を含む場合は ScreenCaptureKit |
| 文字起こし | SpeechAnalyzer と SpeechTranscriber で端末内の音声認識モデルを使用 |
| 字幕の翻訳 | TranslationSession で確定文を翻訳 |
| 決定・宿題・未解決の候補 | キーワード判定。発言右上で修正可能 |
| 要約・質問・発言提案 | Foundation Models の LanguageModelSession で Apple Intelligence を使用 |

外部AIのAPIキーは不要です。Apple Intelligence が使えない場合も、対応する音声認識モデルがあれば文字起こしできます。

## データと制約

- マイクとPC音声を区別します。人物の識別はしません。時刻は認識区間の開始時刻で、同一区間の複数文は同じ時刻になります。
- 分類は主に日本語と英語のキーワードを使います。要約は6件ごとと終了時に更新します。要約・チャットには Apple Intelligence が必要です。質問は開いている会議の要約と直近1400文字を参照します。回答は原文と照合してください。
- 音声ファイルや画面映像は保存しません。履歴・メモ・質問と回答は ~/Library/Application Support/JotBaton/meetings.json に平文で保存します。アプリ独自のクラウド送信・学習処理はありません。書き出し・共有・クリップボードの扱いに注意してください。
- 開発用のローカル署名です。再ビルド後は権限の再許可が必要になることがあります。会議サービス別の動作、長時間収録、翻訳品質は検証中です。

## 確認

```sh
swiftc Sources/Capture.swift Sources/Notes.swift Tests/Check.swift -o build/check
build/check
swiftc -parse-as-library Tests/Audio.swift -o build/prepare
build/prepare
say -v Kyoko -o build/sample.aiff '次回の会議は火曜日に決定しました。月曜日までに資料を作成します。'
build/check build/sample.aiff ja_JP
swiftc Sources/Notes.swift Tests/AI.swift -o build/ai
build/ai
say -v Kyoko -o build/remote.aiff '金曜日の午後に資料を提出します。次の打ち合わせはいつですか。'
swiftc Sources/Capture.swift Tests/Dual.swift -o build/dual
build/dual build/sample.aiff build/remote.aiff
# 日英翻訳モデルを導入した環境で実行
swiftc -DTESTING Sources/*.swift Tests/Flow.swift -o build/flow
build/flow build/sample.aiff
swiftc Sources/{Capture,Notes,Export}.swift Tests/Exports.swift -o build/exports
build/exports
mkdir -p build/test
swiftc -DTESTING Sources/*.swift Tests/PanelCheck.swift -o build/panelcheck
build/panelcheck
```
