#if WHISPER
import AVFoundation
import CryptoKit
import Metal

// One context per capture session. Serialize inference for both channels, without
// sharing language-model history or holding up either audio callback.
actor WhisperDecoder {
    private let context: OpaquePointer
    private let language: String
    private let prompt: String
    static let modelName = "ggml-small-q5_1.bin"

    static func load(_ language: String, prompt: String = "", engine: SpeechEngine = .whisper, model override: URL? = nil) async throws -> WhisperDecoder {
        let turbo = engine == .turbo
        let model = override ?? (turbo ? TurboModel.location : Bundle.main.url(forResource:modelName,withExtension:nil))
        if turbo, let model, !TurboModel.available(at:model) {
            throw Issue(ui("詳細設定からTurboを取得するか、Whisper Smallを選んでください。"))
        }
        guard let model else { throw Issue(ui("Whisperモデルが見つかりません。Apple標準に切り替えてください。")) }
        let data = try Data(contentsOf: model, options: .mappedIfSafe)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let expected = turbo ? TurboModel.digest : "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb"
        guard hash == expected else {
            if turbo { throw Issue(ui("Turboの検証に失敗しました。再ダウンロードしてください。")) }
            throw Issue(ui("Whisperモデルを検証できません。Apple標準に切り替えてください。"))
        }
        try Task.checkCancellation()
        return try WhisperDecoder(language, prompt: prompt, data: data)
    }

    private init(_ locale: String, prompt: String, data: Data) throws {
        self.prompt = locale == "ja-JP" ? prompt : ""
        language = String(locale.prefix(2)).lowercased()
        var settings = whisper_context_default_params()
        settings.use_gpu = MTLCreateSystemDefaultDevice() != nil
        let loaded = data.withUnsafeBytes { bytes in
            whisper_init_from_buffer_with_params(UnsafeMutableRawPointer(mutating: bytes.baseAddress), bytes.count, settings)
        }
        guard let loaded else { throw Issue(ui("Whisperの起動に失敗しました。Apple標準に切り替えてください。")) }
        context = loaded
    }
    deinit { whisper_free(context) }

    // At 16 kHz compare samples 0.25 ms apart. This rejects DC and
    // low-level mains hum without changing the audio or its timestamps.
    // Require several changes in two 20 ms frames so a click isn't speech.
    static func hasActivity(_ samples: [Float]) -> Bool {
        guard samples.count >= 1600 else { return false }
        // Treat a faint noise floor like digital padding around a steady tone.
        // Only trim for analysis, never for decoding or timestamp calculation.
        guard let first = samples.firstIndex(where: { abs($0) > 0.00055 }),
              let last = samples.lastIndex(where: { abs($0) > 0.00055 }) else { return false }
        let sustained = last - first + 1 >= 8000
        var activeFrames = 0
        // Constant tones and steady broadband noise can pass the click test.
        // Only reject sustained, nearly flat energy. Keep short replies.
        var low = Float.infinity
        var high: Float = 0
        for start in stride(from:first,to:last+1,by:320) {
            let end = min(start + 320, last+1)
            var changes = 0
            // A single loud click must not qualify other, barely audible frames.
            var aboveFloor = false
            for i in start..<end {
                if abs(samples[i]) > 0.002 { aboveFloor = true }
                if i >= start + 4 && abs(samples[i] - samples[i-4]) > 0.00055 {
                    changes += 1
                }
                if changes >= 8 && aboveFloor { break }
            }
            if changes >= 8 && aboveFloor { activeFrames += 1 }
            if end-start == 320 && sustained {
                var energy: Float = 0
                for i in start..<end { energy += samples[i]*samples[i] }
                low = min(low,energy)
                high = max(high,energy)
            }
            if activeFrames >= 2 && (!sustained || high > 2*low) { return true }
        }
        return false
    }

    // Both inputs share this decoder. Recheck after waiting for the other input.
    func preview(_ samples: [Float], backlog: WhisperBacklog) -> [Utterance]? {
        guard backlog.canPreview else { return nil }
        return try? recognize(samples)
    }

    func recognize(_ samples: [Float]) throws -> [Utterance] {
        try Task.checkCancellation()
        // Avoid inventing text during silence and pad short final phrases for the encoder.
        guard Self.hasActivity(samples) else { return [] }
        let audio = samples.count >= 16000 ? samples : samples + [Float](repeating: 0, count: 16000-samples.count)
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = Int32(min(4, ProcessInfo.processInfo.activeProcessorCount))
        params.no_context = true
        params.translate = false
        params.token_timestamps = true
        params.print_progress = false
        params.print_timestamps = false
        params.print_realtime = false
        params.suppress_nst = true
        params.temperature_inc = 0
        params.abort_callback = { _ in Task.isCancelled }
        let result = language.withCString { lang in
            params.language = lang
            return prompt.withCString { hint in
                params.initial_prompt = prompt.isEmpty ? nil : hint
                return whisper_full(context, params, audio, Int32(audio.count))
            }
        }
        try Task.checkCancellation()
        guard result == 0 else { throw Issue(ui("Whisperで音声を処理できませんでした。")) }
        let duration = Double(samples.count) / 16000
        var parts = [Utterance]()
        for i in 0..<whisper_full_n_segments(context) {
            let start = max(0,Double(whisper_full_get_segment_t0(context,i))/100)
            let end = min(duration, Double(whisper_full_get_segment_t1(context,i))/100)
            guard start < end else { continue }
            let text = String(cString: whisper_full_get_segment_text(context,i))
            parts += split(text, segment:i, start:start, end:end)
        }
        return Self.removingSilentRepeats(parts, samples:samples)
    }

    // Limit comparisons to one decoder call. Never carry text across sources
    // or chunks, and keep repetitions when the second interval contains speech.
    nonisolated static func removingSilentRepeats(_ parts:[Utterance], samples:[Float]) -> [Utterance] {
        guard parts.count > 1 else { return parts }
        var kept = [Utterance]()
        for part in parts {
            if let prior = kept.last, part.text == prior.text {
                if part.start == prior.start && part.end == prior.end { continue }
                let start = max(0,Int(part.start * 16000))
                let end = min(samples.count,Int((part.end * 16000).rounded(.up)))
                if start < end, samples[start..<end].allSatisfy({ abs($0) <= 0.00055 }) { continue }
            }
            kept.append(part)
        }
        return kept
    }

    // Token pieces may end in the middle of a UTF-8 character. Use byte offsets
    // into the decoded segment and split only at an actual token timestamp.
    private func split(_ text: String, segment: Int32, start: Double, end: Double) -> [Utterance] {
        var offsets = [(byte:Int, time:Double)]()
        var byte = 0
        for index in 0..<whisper_full_n_tokens(context,segment) {
            let token = whisper_full_get_token_data(context,segment,index)
            guard token.id < whisper_token_eot(context) else { continue }
            offsets.append((byte,Double(token.t0)/100))
            byte += strlen(whisper_full_get_token_text(context,segment,index))
        }
        var result = [Utterance]()
        var from = start
        var phrase = ""
        for index in text.indices {
            let char = text[index]
            let space = char.isWhitespace && language == "ja" && ["ました","ません","です","ます"].contains(where:phrase.hasSuffix)
            phrase.append(space ? "。" : char)
            guard space || "。！？!?".contains(char) else { continue }
            let after = text.index(after:index)
            let position = text[..<after].utf8.count
            guard byte == text.utf8.count, let next = offsets.first(where:{ $0.byte >= position }),
                  next.time > from, next.time < end else { continue }
            let clean = phrase.trimmingCharacters(in:.whitespacesAndNewlines)
            if !clean.isEmpty { result.append(Utterance(text:clean,start:from,end:next.time)) }
            from = next.time
            phrase = ""
        }
        let last = phrase.trimmingCharacters(in:.whitespacesAndNewlines)
        if !last.isEmpty { result.append(Utterance(text:last,start:from,end:end)) }
        return result
    }
}

// Prefer natural pauses and keep every sample on the original timeline.
struct WhisperWindow {
    private static let sampleRate = 16000
    private static let frameSize = 320 // 20 ms
    private static let pause = 8000
    private static let shortPause = 1600
    private static let lookback = 19200
    private var pending = [Float]()
    private var scanned = 0
    private var quiet = 0
    private var recentPause: Int?
    private var frames = 0
    private var nextPreview = 38400 // 2.4 seconds
    let file: Bool
    init(file: Bool) { self.file = file }

    mutating func append(_ pcm: [Float], finish: Bool = false) -> [(Double,[Float])] {
        pending.append(contentsOf: pcm)
        var chunks = [(Double,[Float])]()
        let limit = (file ? 24 : 8) * Self.sampleRate
        let minimum = (file ? 12 : 2) * Self.sampleRate
        while scanned + Self.frameSize <= pending.count {
            let next = scanned + Self.frameSize
            let active = pending[scanned..<next].contains { abs($0) > 0.005 }
            if active {
                if quiet >= Self.shortPause { recentPause = scanned - quiet / 2 }
                quiet = 0
            } else {
                quiet += Self.frameSize
            }
            scanned = next
            if scanned >= minimum && quiet >= Self.pause {
                chunks.append(take(scanned))
            } else if scanned == limit {
                // Keep short pauses on both sides of the cut. If speech is
                // continuous, preserve the maximum block length.
                let pause = quiet >= Self.shortPause ? scanned - quiet / 2 : recentPause
                let boundary = pause.flatMap { $0 >= limit - Self.lookback ? $0 : nil }
                    ?? lowFrequencyPause(before:limit) ?? limit
                chunks.append(take(boundary))
            }
        }
        if finish && !pending.isEmpty { chunks.append(take(pending.count)) }
        return chunks
    }

    // A faint hum can mask a pause from the peak detector. Only use this
    // fallback at the hard limit, so it cannot end a quiet utterance early.
    private func lowFrequencyPause(before limit:Int) -> Int? {
        var length = 0
        for end in stride(from:limit,to:limit-Self.lookback,by:-Self.frameSize) {
            let start = end-Self.frameSize
            let quietFrame = (start..<end).allSatisfy { i in
                abs(pending[i]) <= 0.012 && abs(pending[i]-pending[i-4]) <= 0.0012
            }
            if quietFrame {
                length += Self.frameSize
            } else if length >= Self.shortPause {
                return end + length/2
            } else {
                length = 0
            }
        }
        return length >= Self.shortPause && length < Self.lookback ? limit-length/2 : nil
    }

    // Read the current prefix without moving the final transcription boundary.
    // Skip stale checkpoints, pauses and the last second before a forced cut.
    mutating func preview() -> (Double,[Float])? {
        guard !file, scanned >= nextPreview else { return nil }
        nextPreview = scanned < 83200 ? 83200 : Int.max // 5.2 seconds
        guard scanned < 7 * Self.sampleRate, quiet < 2560 else { return nil }
        return (Double(frames)/Double(Self.sampleRate),pending)
    }

    private mutating func take(_ count: Int) -> (Double,[Float]) {
        let chunk = (Double(frames) / Double(Self.sampleRate), Array(pending.prefix(count)))
        pending.removeFirst(count)
        frames += count
        nextPreview = 38400
        scanned = 0
        quiet = 0
        recentPause = nil
        return chunk
    }
}

struct WhisperOutput {
    let decoder: WhisperDecoder
    let name: String
    let voices: VoiceGroups?
    let receive: Receive
    let timeline = AudioTimeline()

    func process(_ blocks: [(Double,[Float])], clearingPreview: Bool = false) async throws {
        for (i,block) in blocks.enumerated() {
            let (offset, pcm) = block
            let parts = try await decoder.recognize(pcm)
            if i == 0 && clearingPreview && parts.isEmpty {
                await receive(name,"",true,timeline.map(offset),timeline.map(offset,end:true),nil)
            }
            for part in parts {
                var speaker: String?
                if let voices {
                    let from = Int(part.start * 16000)
                    let to = min(pcm.count, Int(part.end * 16000))
                    if from < to { speaker = try? await voices.label(Array(pcm[from..<to]), source: name) }
                }
                try Task.checkCancellation()
                await receive(name, part.text, true, timeline.map(offset + part.start),
                              timeline.map(offset + part.end, end: true), speaker)
            }
        }
    }

    func transcribe(_ url: URL) async throws {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: UInt32(rate)) else {
            throw Issue(ui("録音を読み込めません。"))
        }
        var window = WhisperWindow(file: true)
        while file.framePosition < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer)
            guard buffer.frameLength > 0 else { break }
            let pcm = AudioTimeline.mono(buffer)
            guard !pcm.isEmpty else { throw Issue(ui("録音の音声形式を変換できません。")) }
            try await process(window.append(pcm))
        }
        try await process(window.append([], finish: true))
    }
}

// Callback sizes vary by device. Limit queued PCM by duration as well as
// buffer count. Once overloaded, drain only the contiguous prefix.
final class WhisperBacklog: @unchecked Sendable {
    private let lock = NSLock()
    private var remaining = 20 * 16000
    private var full = false
    private var finishing = false
    var isFinishing: Bool { lock.withLock { finishing } }
    var canPreview: Bool {
        lock.withLock { !finishing && !full && remaining >= 20 * 16000 - 4000 }
    }
    func finish() { lock.withLock { finishing = true } }
    func reserve(_ frames: Int) -> Bool {
        lock.withLock {
            guard !full, frames <= remaining else { full = true; return false }
            remaining -= frames
            return true
        }
    }
    func consumed(_ frames: Int) {
        lock.withLock { remaining += frames }
    }
}

final class WhisperChannel: AudioFeed {
    private let backlog = WhisperBacklog()
    private let input = AsyncStream.makeStream(of: [Float].self, bufferingPolicy: .bufferingOldest(1200))
    private let output: WhisperOutput
    private let consumer: Task<Void,Never>

    init(_ output: WhisperOutput, wantsPreview: @escaping @MainActor () -> Bool = { false }, failed: @escaping CaptureFailure) throws {
        self.output = output
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1) else {
            throw Issue(ui("Whisper用の音声形式を準備できません。"))
        }
        consumer = Task { [stream = input.stream, backlog] in
            var window = WhisperWindow(file: false)
            var hasPreview = false
            do {
                for await samples in stream {
                    backlog.consumed(samples.count)
                    try Task.checkCancellation()
                    let blocks = window.append(samples)
                    if !blocks.isEmpty {
                        try await output.process(blocks,clearingPreview:hasPreview)
                        hasPreview = false
                    }
                    guard let (offset,pcm) = window.preview(), backlog.canPreview,
                          await wantsPreview() else { continue }
                    // A preview is optional. A failed draft must not stop recording.
                    guard let draft = await output.decoder.preview(pcm,backlog:backlog),
                          !backlog.isFinishing,
                          !Task.isCancelled, !draft.isEmpty, await wantsPreview() else { continue }
                    let text = draft.map(\.text).joined(separator:" ")
                    await output.receive(output.name,text,false,output.timeline.map(offset),
                                         output.timeline.map(offset+Double(pcm.count)/16000,end:true),nil)
                    hasPreview = true
                }
                try Task.checkCancellation()
                try await output.process(window.append([], finish: true),clearingPreview:hasPreview)
            } catch {
                if !Task.isCancelled { await failed(error) }
            }
        }
        super.init(output.name, fmt, reuseOutput:true)
    }
    override func consume(_ buffer: AVAudioPCMBuffer, time: Double?) throws {
        guard backlog.reserve(Int(buffer.frameLength)) else {
            throw Issue(ui("Whisperの認識が追いつきません。Apple標準での収録をお試しください。"))
        }
        output.timeline.append(buffer, time: time, keep: false)
        if case .dropped = input.continuation.yield(AudioTimeline.mono(buffer)) {
            input.continuation.finish()
            throw Issue(ui("Whisperの認識が追いつきません。Apple標準での収録をお試しください。"))
        }
    }
    func finish(discard: Bool) async {
        backlog.finish()
        if discard { consumer.cancel() }
        input.continuation.finish()
        await consumer.value
    }
}
#endif
