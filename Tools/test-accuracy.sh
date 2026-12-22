#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Tools/whisper.sh
mkdir -p build/cache
swiftc -swift-version 5 -module-cache-path "$PWD/build/cache" "${whisper_flags[@]}" -DTESTING Sources/*.swift Tests/AccuracyCheck.swift -o build/whisper/accuracy
if [[ $# == 0 ]]; then
    say -v Kyoko -o build/whisper/mixed.aiff 'ノーションに議事録を残して、フィグマでデザインを確認します。'
    say -v Kyoko -o build/whisper/product1.aiff 'ギットハブでコードを確認し、スラックに結果を送ります。'
    say -v Kyoko -o build/whisper/product2.aiff 'ジャバスクリプトからタイプスクリプトに移行します。'
    say -v Kyoko -o build/whisper/product3.aiff 'ピーディーエフとシーエスブイを添付してください。'
    say -v Kyoko -o build/whisper/product4.aiff 'グーグルドライブに保存して、グーグルミートで共有します。'
    say -v Kyoko -o build/whisper/product5.aiff 'ドッカーとパイソンのバージョンを確認します。'
    say -v Kyoko -o build/whisper/fourth.aiff '開発チームと営業チームで進捗を確認してから、予算の見直しについて相談しましょう。'
    say -v Kyoko -r 245 -o build/whisper/fast.aiff '四半期ごとの売上高と営業利益を集計して、経営企画部に提出してください。'
fi
build/whisper/accuracy "$@"
