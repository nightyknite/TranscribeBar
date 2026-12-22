#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Tools/whisper.sh
mkdir -p build/cache
swiftc -swift-version 5 -module-cache-path "$PWD/build/cache" "${whisper_flags[@]}" -DTESTING Sources/*.swift Tests/WhisperCheck.swift -o build/whisper/check
if [[ "${1:-}" == "--cached" ]]; then
    shift
else
    say -v Kyoko -o build/whisper/sample.aiff '次回の会議は火曜日に決定しました。月曜日までに資料を作成します。'
    say -v Kyoko -o build/whisper/remote.aiff '金曜日の午後に資料を提出します。次の打ち合わせはいつですか。'
    say -v Kyoko -o build/whisper/third.aiff '新製品の発売日は来週の水曜日です。問い合わせの担当者はまだ決まっていません。'
    say -v Kyoko -o build/whisper/fourth.aiff '開発チームと営業チームで進捗を確認してから、予算の見直しについて相談しましょう。'
    say -v Kyoko -r 245 -o build/whisper/fast.aiff '四半期ごとの売上高と営業利益を集計して、経営企画部に提出してください。'
    say -v Kyoko -r 225 -o build/whisper/terms.aiff '見積書の有効期限と発注書の送付先は、経理担当の佐藤さんに確認中です。'
    say -v Kyoko -o build/whisper/mixed.aiff 'ノーションに議事録を残して、フィグマでデザインを確認します。'
fi
build/whisper/check "$@"
if [[ "${1:-}" == "--summary-only" ]]; then exit 0; fi
swiftc -O -module-cache-path "$PWD/build/cache" Sources/EchoFilter.swift Tests/EchoCheck.swift -o build/whisper/echo-check
build/whisper/echo-check build/whisper/sample.aiff
