#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
package="${1:-$HOME/Library/Application Support/JotBaton/Models/ReDimNet2-B6.mlpackage}"
mkdir -p build/speaker19 build/cache
for name in Kyoko Eddy Flo; do
 voice="$name"
 if [ "$name" != Kyoko ]; then voice=$(say -v '?' | awk -v n="$name" '$1==n && /ja_JP/ { print $1" "$2;exit }'); fi
 say -v "$voice" -o build/speaker19/$name-0.aiff '次回の会議は火曜日に決定しました。'
 say -v "$voice" -o build/speaker19/$name-1.aiff '新製品の発売日は来週の水曜日です。'
 say -v "$voice" -o build/speaker19/$name-2.aiff '予算を確認して、明日までに報告します。'
done
swiftc -DTESTING -module-cache-path "$PWD/build/cache" Sources/*.swift Tests/SpeakerVoices.swift -o build/speaker19/voices
build/speaker19/voices "$package"
