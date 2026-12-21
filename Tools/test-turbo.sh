#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Tools/whisper.sh
mkdir -p build/cache
swiftc -swift-version 5 -module-cache-path "$PWD/build/cache" "${whisper_flags[@]}" -DTESTING Sources/*.swift Tests/TurboCheck.swift -o build/whisper/turbo-check
say -v Kyoko -o build/whisper/mixed.aiff 'ノーションに議事録を残して、フィグマでデザインを確認します。'
build/whisper/turbo-check "$@"
