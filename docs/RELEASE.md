# TranscribeBar の配布手順

リポジトリのルートで実行します。アプリのバージョンは `Info.plist` から取得します。バージョンを更新する際は `CFBundleShortVersionString` と `CFBundleVersion` の両方を変更してください。

## ローカルで検証する

```sh
bash package.sh local
bash Tools/verify-dmg.sh local
```

`build/1.3.3/local/` にローカル署名の `TranscribeBar-1.3.3-arm64-local.dmg` と SHA-256 ファイルを作成します。検証スクリプトはDMGを一時的に読み取り専用で開き、バージョン、アイコン、WhisperモデルのSHA-256、ライセンス、実行形式、署名、Applicationsへのリンクを確認します。Ollama本体やそのモデル、ローカルの設定と履歴は同梱しません。検証用DMGは未公証のため、一般配布には使用しないでください。

## Developer ID で署名して公証する

配布用の Mac で、有効な Developer ID Application 証明書と対応する秘密鍵、および Apple の公証用に設定したキーチェーンプロファイルを使用します。[Apple の公証手順](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/)も確認してください。証明書の有効性とプロファイル名を確認し、対話式に変数を設定します。パスワードや秘密鍵をリポジトリに保存しないでください。

```sh
security find-identity -v -p codesigning
echo "Developer ID Application で始まる証明書名を入力"
read -r DEVELOPER_ID
echo "notarytool に登録したキーチェーンプロファイル名を入力"
read -r NOTARY_PROFILE
export DEVELOPER_ID NOTARY_PROFILE
bash package.sh release && bash Tools/verify-dmg.sh release
```

`release` は Hardened Runtime とマイク入力の権限を指定してアプリを署名し、DMGを署名して Apple へ送信します。公証の受理、チケットの添付と検証、Gatekeeper の評価に成功した場合に `build/1.3.3/release/` に出力します。失敗した場合は以前の出力が残っている可能性があるため、そのまま公開しないでください。署名用プロファイルがなくてもローカルビルドは可能です。

## GitHub Releases に掲載する

ソースコードのみを公開する場合は、検証済みのコミットを対象にバージョンタグを作成し、変更点とソースからの起動手順をリリースノートに記載します。GitHub がタグのソースアーカイブを用意します。

インストーラを配布する場合は、以下も確認します。

1. 公証を通したDMGを別の対応 Mac で試します。Applications にコピーして起動し、初回ガイド、設定の再表示、権限を許可しない状態でのサンプル表示、マイクとPC音声の音量確認、書き出しを確認します。
2. GitHub の [Releases](https://github.com/nightyknite/TranscribeBar/releases) で、検証したコミットを対象にタグ `v1.3.3` の下書きを作成します。変更点と動作条件を本文に記載します。
3. 検証済みの `TranscribeBar-1.3.3-arm64.dmg` と `TranscribeBar-1.3.3-arm64.dmg.sha256` の2つを添付します。内容を確認してから公開します。ビルドフォルダ全体やローカル版は添付しません。
