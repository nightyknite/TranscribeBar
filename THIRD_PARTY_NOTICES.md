# TranscribeBar v1.18.0 の第三者ソフトウェア

## アプリに含まれるもの

| 名称 | 利用箇所 | ライセンスと同梱ファイル |
| --- | --- | --- |
| [whisper.cpp v1.9.6](https://github.com/ggml-org/whisper.cpp/tree/v1.9.6) と同梱のggml | 音声認識の推論エンジン | MIT · whisper.cpp-LICENSE.txt |
| [OpenAI Whisper](https://github.com/openai/whisper) Small 多言語版の[量子化モデル](https://huggingface.co/ggerganov/whisper.cpp/tree/5359861c739e955e79d9a303bcbc70fb988958b1) | ggml-small-q5_1.bin | MIT · Whisper-LICENSE.txt |

ライセンス全文はアプリの「パッケージの内容を表示」から Contents/Resources 内で確認できます。ビルド時にwhisper.cppの配布元のLICENSEと、リポジトリの Tools/Whisper-LICENSE.txt をコピーします。

## 必要に応じて別途取得するもの

- [Whisper Large v3 Turbo](https://huggingface.co/ggerganov/whisper.cpp/blob/main/ggml-large-v3-turbo-q5_0.bin) の量子化モデル Q5_0 は任意で取得します（MIT、Whisper-LICENSE.txt）。
- 話者推定用の [ReDimNet2-B6 Core ML](https://huggingface.co/Yehor/ReDimNet2-B6-CoreML) は配布元でMITと表示されています。[元の実装](https://github.com/PalabraAI/redimnet2) も参照してください。
- [Ollama](https://github.com/ollama/ollama) はMIT。アプリから取得するmacOS版は v0.40.24 です。別途インストールしたものを使う場合はその版の条件が適用されます。
- 推奨モデル qwen3:4b の[元モデル Qwen3-4B](https://huggingface.co/Qwen/Qwen3-4B) はApache-2.0。利用するモデルごとに配布元の条件を確認してください。Ollama本体のライセンスは各モデルの利用許諾を兼ねません。

macOSの音声認識、翻訳、Foundation Models、SQLiteなどはシステムが提供します。TranscribeBarの独自部分に関する通知は第三者のライセンスを変更しません。

## English

Whisper Large v3 Turbo Q5_0 is an optional download under the MIT license (Whisper-LICENSE.txt). The app bundles whisper.cpp v1.9.6 with ggml and a quantized multilingual OpenAI Whisper Small model. The MIT notices are in Contents/Resources/whisper.cpp-LICENSE.txt and Whisper-LICENSE.txt.

Optional downloads include the ReDimNet2-B6 Core ML speaker model and Ollama (MIT). The recommended qwen3:4b model is based on Qwen3-4B (Apache-2.0). Review the terms of each model separately. Links to the respective projects are listed above. macOS supplies speech recognition, translation, Foundation Models and SQLite.
