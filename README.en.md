# <img src="docs/icon.png" width="56" alt=""> TranscribeBar

[日本語](README.md) · English

Transcribe a conversation, call or video on your Mac without inviting a bot. Choose the microphone, system audio, or both. Read live captions and save the transcript locally. Requires Apple silicon and macOS 26 or later.

![Choose a source, language and captions](docs/mini-en.png)

[Build from source](#developer-build) · [First recording](#first-recording) · [Choose a model](#language-and-recognition) · [Export transcripts](#review-and-export)

## What's new in v2.1.0

- **Japanese transcripts** — In **Settings → Dictionary and speakers**, enable **Use English spellings in Japanese transcripts** and save. From the next recording or import, the app uses the words that follow a name to resolve phrases such as フィグまでデザイン → Figmaでデザイン.
- **Background noise** — Whisper Small and Large v3 Turbo automatically filter out more clicks and steady tones surrounded by faint noise.
- **Repeated text** — Within one recognition pass, both Whisper models drop consecutive identical text when the timestamps match or the second interval is nearly silent.

Version 2.1.0 is available as source code only. See the [rights notice](LICENSE).

## First recording

1. Open TranscribeBar. The first-run guide lets you check permissions before recording. Get consent from everyone involved.
2. Choose **Mic** for an in-person conversation, **System audio** for a video, or **Both** for a call. System audio can include notifications. Use headphones to reduce echo.
3. Select the spoken language and turn on **Captions** if needed. Click **Start transcription**.
4. Check the meters on the floating bar. You can pause, resume or toggle captions. Click **Stop** to finish. Closing the main window leaves recording active.

![Recording bar with two audio meters](docs/live-en.png)

Choose **History** to try the sample, or **Import audio** to transcribe an existing file. Neither requires microphone or system audio access.

With **Both**, TranscribeBar keeps the first finalized transcript when the two inputs closely match in wording, timing and volume changes. It compares up to 60 seconds of levels in memory. Short replies and partial captions can still appear twice. Simultaneous identical phrases may be merged. Whisper also filters steady noise, which can sometimes exclude speech with little variation in volume.

## Language and recognition

The app follows your Mac’s preferred language. To override it, choose TranscribeBar under System Settings → General → Language & Region → Applications, select English or Japanese, then reopen the app. Select a recognition model in the top right of the mini panel or under **Recognition** when you start a meeting or import a file. The app remembers your spoken language and model on this Mac. If the saved model is missing, it starts with Apple. At launch, captions are off and the input returns to the default chosen during setup.

- **Apple** shows partial captions as you speak. Your Mac may need to download a speech model first.
- **Whisper Large v3 Turbo** is optional. Open **Advanced** for a new meeting or audio import, then select **Download Whisper Large v3 Turbo (574 MB)**. The app verifies the download from Hugging Face and selects it automatically. After installation, Turbo works offline and can also be selected from the menu bar. It uses more memory and processing time than Small.
- **Whisper Small** runs locally using the bundled model. Very quiet speech may be missed.
- To translate captions, download both languages and choose a target in **Advanced**. Captions can appear in screen shares and screenshots.

With the caption window open, both Whisper models try to generate previews at about 2.4 and 5.2 seconds of continuous speech. Allow extra time for recognition. Previews cost additional processing time and may be skipped when the Mac falls behind. Wording can change until a pause or the eight-second limit triggers final recognition. Only final text is saved, summarized or translated. Audio imports skip previews. Near a forced cut, Whisper also looks for pauses masked by faint low-frequency hum. It ignores silence and faint background noise around a steady tone when checking for changes in volume. Within one recognition pass, Whisper drops consecutive identical text if both timestamps match or the second interval is nearly silent. Repetitions with audible speech at distinct times are kept.

For Japanese recordings and imports, turn on **Use English spellings in Japanese transcripts** in **Dictionary and speakers** and save. Both engines can then normalize selected names and abbreviations such as チャット GPT → ChatGPT, フィグマ → Figma and ピー ディー エフ → PDF. Full-width letters and spaced abbreviations such as ＡＰＩ and P D F are supported. Custom dictionary entries take priority. This option is off by default because everyday words such as ズーム can also match. It cannot restore missed speech.

For Japanese speech in either **Whisper** model, enable both **Apply dictionary corrections** and **Use English spellings in Japanese transcripts**. Enter a correction such as ノーション → Notion. Starting with the next recording or import, Whisper uses up to four distinct replacement terms in dictionary order as on-device recognition hints. Each term must contain a Latin letter and use 2–32 ASCII characters in up to three words. If unrelated speech picks up these terms, turn off English spellings to keep only your custom post-transcription corrections.

## Speaker labels

Enable speaker detection in **Dictionary and speakers** after downloading the optional model. TranscribeBar adjusts quiet speech and uses stable pitch estimates to help distinguish similar voices. Short or ambiguous turns may remain unlabeled.

Choose **Edit speaker** on an utterance to name it or update the same estimated speaker on the same input. Check the number of affected utterances before saving. Other manually assigned names and names from older versions are preserved unless you choose to overwrite them.

## Interruptions and recovery

Recording pauses on a sleep notification, a microphone engine configuration change in Mic mode, or an input error. Check the input and resume manually. Whisper buffers up to 20 seconds or 1,200 pending buffers per live input, whichever comes first. If processing falls behind, recording pauses. Audio beyond the limit or during an interruption cannot be recovered.

TranscribeBar retries a locked history write once, in order. If the warning persists, keep the app open and retry saving or export your transcript. After a crash, only data already written to disk can be recovered.

## Review and export

During recording, TranscribeBar keeps one earlier summary in memory to avoid reprocessing the entire meeting when recent speech arrives out of order. Editing an earlier transcript or changing the template rebuilds the summary.

Open **Summary** to see highlights and **Ask about this meeting** to check a detail. The meeting notes format quotes the original speech and links to timestamps. Excerpts keep their original language. Standalone greetings and routine checks such as “Can you hear me?” are omitted from meeting notes and kept in the transcript. Other summary templates and chat request responses in the interface language. Existing records are not rewritten when you switch languages.

Meeting notes can replace an earlier decision with an explicit correction or show a withdrawal under highlights. For example, “We moved the launch date to Friday” can replace a prior date. Conditional statements such as “We decided to launch once approved” are excluded from decisions. The same field must be named and the previous quote must be unambiguous. Vague references and changes in wording may leave earlier decisions in the notes. The original transcript and its labels are preserved. Regenerate notes to apply this to an older meeting.

Choose **Settings → AI and titles** to use Apple Intelligence or a local Ollama model. AI is optional for transcription. Check decisions, owners and deadlines against the original discussion.

| Action | Result |
| --- | --- |
| Copy transcript | Finalized speech with timestamps and source labels |
| Export | TXT, Markdown notes, SRT captions or JSON speech records |
| Copy for AI… | Preview a prompt and JSON Lines transcript, then copy or save Markdown |

Meetings are saved automatically on this Mac. Use **Export** to save a separate file. Until the first utterance is finalized, only Markdown notes can be exported or copied.

Copy for AI does not send anything automatically. Check masking before sharing. Other exports contain unmasked data. JSON field names stay the same, but source labels follow the interface language.

## Data and access

Audio and screen video are not saved by the app. Local history is stored under `~/Library/Application Support/JotBaton/` without app-level encryption. If system audio fails, check System Settings → Privacy & Security → Screen & System Audio Recording, allow the installed copy of TranscribeBar and restart it.

[Privacy](PRIVACY.md#english) · [Draft terms](TERMS.md#english) · [Security](SECURITY.md#english) · [Third-party notices](THIRD_PARTY_NOTICES.md#english)

## Developer build

The authors reserve rights to the original work. Publishing source and build instructions grants no additional license. Review [LICENSE](LICENSE) before use.

For authorized builds, install the macOS 26 SDK, Swift compiler and CMake. The first build downloads and verifies whisper.cpp and the multilingual Whisper Small model. From the repository root run

```sh
bash build.sh
open build/2.1.0/TranscribeBar.app
```

This creates a locally signed development build. The local DMG is not notarized for distribution.
