#!/bin/bash
# Source from the project root to populate whisper_flags for swiftc.
set -euo pipefail
root="$PWD/build/whisper"
whisper_version=1.9.6
src="$root/whisper.cpp-$whisper_version"
obj="$root/static-$whisper_version"
archive="$root/v$whisper_version.tar.gz"
mkdir -p "$root"
if [[ ! -s "$archive" ]]; then
    curl -fsSL --retry 2 "https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v$whisper_version" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
echo "7ab15dc88022d2425ad94dcffd8abbf1b6d7018089b4e48d6b40780738e0b445  $archive" | shasum -a 256 -c -
if [[ ! -f "$src/.extracted" ]]; then
    tar -xzf "$archive" -C "$root"
    touch "$src/.extracted"
fi
cmake -S "$src" -B "$obj" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=OFF \
    -DWHISPER_BUILD_SERVER=OFF -DGGML_NATIVE=OFF -DGGML_METAL_EMBED_LIBRARY=ON \
    -DGGML_OPENMP=OFF -DGGML_BLAS=OFF -DGGML_CCACHE=OFF
cmake --build "$obj" --target whisper --parallel 4
whisper_flags=(-DWHISPER -import-objc-header "$src/include/whisper.h" -I "$src/ggml/include"
    "$obj/src/libwhisper.a" "$obj/ggml/src/libggml.a" "$obj/ggml/src/libggml-base.a"
    "$obj/ggml/src/libggml-cpu.a" "$obj/ggml/src/ggml-metal/libggml-metal.a"
    -lc++ -framework Accelerate -framework Metal -framework MetalKit)
model="$root/ggml-small-q5_1.bin"
if [[ ! -s "$model" ]]; then
    curl -fsSL --retry 2 https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small-q5_1.bin -o "$model.part"
    mv "$model.part" "$model"
fi
echo "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb  $model" | shasum -a 256 -c -
