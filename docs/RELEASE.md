# TranscribeBar の配布手順

リポジトリのルートで実行します。アプリのバージョンは `Info.plist` から取得します。バージョンを更新する際は `CFBundleShortVersionString` と `CFBundleVersion` の両方を変更してください。

## ローカルで検証する

```sh
bash package.sh local
bash Tools/verify-dmg.sh local
```

`build/2.1.0/local/` にローカル署名の `TranscribeBar-2.1.0-arm64-local.dmg` と SHA-256 ファイルを作成します。検証スクリプトはDMGを一時的に読み取り専用で開き、バージョン、アイコン、WhisperモデルのSHA-256、ライセンス、実行形式、署名、Applicationsへのリンクを確認します。Ollama本体やそのモデル、ローカルの設定と履歴は同梱しません。検証用DMGは未公証のため、一般配布には使用しないでください。

## Developer ID で署名して公証する

配布用の Mac で、有効な Developer ID Application 証明書と対応する秘密鍵、および Apple の公証用に設定したキーチェーンプロファイルを使用します。[Apple の公証手順](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/)も確認してください。証明書の有効性とプロファイル名を確認し、対話式に変数を設定します。パスワードや秘密鍵をリポジトリに保存しないでください。

証明書の取得は[AppleのDeveloper ID証明書の手順](https://developer.apple.com/help/account/certificates/create-developer-id-certificates)を参照してください。別のMacで発行した証明書を使う場合は、対応する秘密鍵が署名するMacのキーチェーンにも必要です。公証用の認証は `xcrun notarytool store-credentials` でキーチェーンに登録できます。登録に使ったプロファイル名を控えてください。

```sh
security find-identity -v -p codesigning
echo "Developer ID Application で始まる証明書名を入力"
read -r DEVELOPER_ID
echo "notarytool に登録したキーチェーンプロファイル名を入力"
read -r NOTARY_PROFILE
export DEVELOPER_ID NOTARY_PROFILE
bash package.sh check-release
bash package.sh release && bash Tools/verify-dmg.sh release
```

`check-release` はビルド前に署名証明書と公証サービスへの認証を確認します。`release` は Hardened Runtime とマイク入力の権限を指定してアプリを署名し、DMGを署名して Apple へ送信します。公証の受理、チケットの添付と検証、Gatekeeper の評価に成功した場合に `build/2.1.0/release/` に出力します。Appleからの公証結果は、失敗時に同じフォルダ内の `notarization.*` に保存されます。以前の出力が残っている可能性があるため、そのまま公開しないでください。署名用プロファイルがなくてもローカルビルドは可能です。

## GitHub Releases に掲載する

ソースコードのみを公開する場合は、検証済みのコミットを対象にバージョンタグを作成し、変更点とソースからの起動手順をリリースノートに記載します。GitHub がタグのソースアーカイブを用意します。

インストーラを配布する場合は、以下も確認します。

1. 公証を通したDMGを別の対応 Mac で試します。Applications にコピーして起動し、初回ガイド、設定の再表示、権限を許可しない状態でのサンプル表示、マイクとPC音声の音量確認、書き出しを確認します。
2. GitHub の [Releases](https://github.com/nightyknite/TranscribeBar/releases) で、ビルドしたコミットとタグが一致するリリースを開きます。対象のリリースがない場合は下書きを作成し、変更点と動作条件を記載します。
3. 検証済みの `TranscribeBar-2.1.0-arm64.dmg` と `TranscribeBar-2.1.0-arm64.dmg.sha256` の2つを添付します。内容を確認してから公開します。ビルドフォルダ全体やローカル版は添付しません。

## v2.1.0 の公開前確認

[リリースノート案](RELEASE_NOTES_v2.1.0.md)はソースコードのみの公開を想定しています。

### v2.1.0（ビルド 39）のローカル検証結果

- 合成音声6文で英字補正後の一致数は Small、Turbo ともに12語中12語でした。全文の編集距離は158文字に対して Small が2、Turbo が0でした。
- 微小な雑音を伴う電子音とクリック音の除外、重複判定、短い音声を伴う反復の保持を確認しました。

### v2.0.0（ビルド 38）のローカル検証結果（2026年12月25日）

- 初回設定、録音状態の遷移、強制終了からの復旧、1万件の保存と再読み込み、5種類の書き出しを確認しました。2時間分の模擬発言は順次到着、遅延到着、高頻度更新のいずれも2,400件を復元できました。
- 合成音声の読み込みから翻訳、要約、保存、他の AI 向けの出力まで確認しました。Apple Intelligence を使ったテストでは、訂正後の公開日が反映され、予算の決定事項も残りました。
- `bash Tools/test-accuracy.sh` の日本語合成音声で、表記補正後に英語の製品名などが一致した数は Small が12語中10語、Large v3 Turbo が12語中12語でした。実会議全体の認識率はこのテストから判断できません。
- ローカル DMG の SHA-256、アプリの署名、Info.plist、同梱文書、モデルを検証しました。Apple の公証は行っていません。

### 残る確認事項

- [権利通知](../LICENSE) は追加許諾を保留しています。第三者向けに配布する前に利用範囲と[利用規約案](../TERMS.md)を確定し、同梱文書も更新してください。
- 名称・画面デザイン・実装に関する第三者の権利を確認し、利用するモデルと[第三者ライセンス一覧](../THIRD_PARTY_NOTICES.md)を照合します。
- [セキュリティ報告手順](../SECURITY.md) の非公開窓口が利用可能か確認します。
- 参加者の同意を得たテスト環境で長時間収録し、入力の切り替えや一時停止を挟んで、保存・再起動後の発言と時刻を確認します。模擬データの保存テストとは別に行います。
