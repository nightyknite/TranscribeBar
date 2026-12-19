#!/bin/bash
# Standalone, optional local server. Does not modify the system Ollama install.
set -euo pipefail
cd "$(dirname "$0")/.."
directory="$PWD/build/ollama"
mkdir -p "$directory/home" "$directory/bin"
export HOME="$directory/home" OLLAMA_MODELS="$directory/models"
export OLLAMA_HOST=127.0.0.1:11434 OLLAMA_NO_CLOUD=1 OLLAMA_KEEP_ALIVE=1m
binary="$directory/bin/ollama"
case "${1:-serve}" in
    setup)
        archive="$directory/ollama-darwin.tgz"
        if [[ ! -s "$archive" ]]; then
            curl -fsSL --retry 2 https://github.com/ollama/ollama/releases/download/v0.40.24/ollama-darwin.tgz -o "$archive.part"
            mv "$archive.part" "$archive"
        fi
        echo "c80e7b0e96d5ba001f5c3a46c4d9eab36274c8a108c1523d093f68d0550a8eb1  $archive" | shasum -a 256 -c -
        tar -xzf "$archive" -C "$directory/bin"
        ;;
    serve)
        if [[ ! -x "$binary" ]]; then echo '先に bash Tools/ollama-local.sh setup を実行してください。' >&2; exit 1; fi
        exec "$binary" serve ;;
    pull) exec "$binary" pull "${2:-qwen3:4b}" ;;
    *) echo 'Usage: bash Tools/ollama-local.sh [setup|serve|pull [model]]' >&2; exit 2 ;;
esac
