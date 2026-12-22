#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Tools/whisper.sh
mkdir -p build/cache
swiftc -swift-version 5 -module-cache-path "$PWD/build/cache" "${whisper_flags[@]}" -DTESTING Sources/*.swift Tests/LatencyCheck.swift -o build/whisper/latency
say -v Kyoko -o build/whisper/latency.aiff '開発チームと営業チームで進捗を確認してから、予算の見直しについて相談しましょう。'
build/whisper/latency
