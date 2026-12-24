import AVFoundation
import AppKit
import ScreenCaptureKit
import Speech

struct Issue: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}

enum AudioAccess: String, CaseIterable, LocalizedError {
    case microphone = "マイク"
    case system = "PC音声"

    static func denied(_ error:Error) -> AudioAccess? {
        if let access = error as? AudioAccess { return access }
        let cause = error as NSError
        guard cause.domain == SCStreamError.errorDomain,
              cause.code == SCStreamError.Code.userDeclined.rawValue else { return nil }
        return .system
    }

    var errorDescription:String? {
        switch self {
        case .system: return ui("PC音声を取得できません。システム設定の「プライバシーとセキュリティ」→「画面収録とシステムオーディオ録音」でTranscribeBarを許可し、アプリを終了して開き直してください。")
        case .microphone: return ui("マイクを使用できません。システム設定の「プライバシーとセキュリティ」→「マイク」でTranscribeBarを許可してください。")
        }
    }
}

typealias Receive = @MainActor (String, String, Bool, Double, Double, String?) -> Void

// Each input owns a converter and is fed from one serial callback queue.
class AudioFeed {
    let name: String
    let format: AVAudioFormat
    var converter: AVAudioConverter?
    var echo: EchoFilter?
    var meter: (@MainActor (String,Double)->Void)?
    private var peak = 0.0
    private var frames = 0
    private var lastDisplay: (bars:Int, percent:Int)?
    private let reuseOutput: Bool
    private var scratch: AVAudioPCMBuffer?
    private func measure(_ pcm: AVAudioPCMBuffer, peakHint: Float?) {
        guard let meter else { return }
        let n = Int(pcm.frameLength)
        if let peakHint {
            peak = max(peak,Double(peakHint))
        } else if let samples = pcm.int16ChannelData?[0] {
            for i in 0..<n { peak = max(peak,abs(Double(samples[i]))/32768) }
        } else if let samples = pcm.floatChannelData?[0] {
            for i in 0..<n { peak = max(peak,abs(Double(samples[i]))) }
        }
        frames += n
        if Double(frames) >= format.sampleRate * 0.1 {
            let value = min(1,max(0,1+log10(max(peak,0.001))/3))
            frames = 0
            peak = 0
            // Eight bars also cover the mini panel's four bars. Preserve
            // accessibility percentage changes and the initial silent reading.
            let display = (bars:Int(ceil(value*8)), percent:Int(value*100))
            if let lastDisplay, lastDisplay == display { return }
            lastDisplay = display
            Task { @MainActor [name] in meter(name,value) }
        }
    }
    // Only opt in when consume finishes reading or copying PCM synchronously.
    // Apple Speech retains AnalyzerInput buffers past the end of this call.
    init(_ name: String, _ format: AVAudioFormat, reuseOutput: Bool = false) {
        self.reuseOutput = reuseOutput
        self.name = name
        self.format = format
    }
    func feed(_ sample: CMSampleBuffer, time:Double? = nil) throws {
        guard sample.isValid, sample.dataReadiness == .ready, sample.numSamples > 0,
              let description = sample.formatDescription else { return }
        let fmt = AVAudioFormat(cmAudioFormatDescription: description)
        try sample.withAudioBufferList { list, _ in
            guard let pcm = AVAudioPCMBuffer(pcmFormat: fmt, bufferListNoCopy: list.unsafePointer),
                  pcm.frameCapacity >= sample.numSamples else { throw Issue(ui("音声を読み取れません")) }
            pcm.frameLength = AVAudioFrameCount(sample.numSamples)
            try feed(pcm,time:time)
        }
    }
    func feed(_ buffer: AVAudioPCMBuffer, time:Double? = nil) throws {
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
        }
        let count = ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate)
        guard let converter else { throw Issue(ui("音声形式を変換できません")) }
        let capacity = UInt32(count)+32
        let out: AVAudioPCMBuffer
        if let scratch, scratch.frameCapacity == capacity {
            out = scratch
            out.frameLength = 0
        } else {
            guard let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:capacity) else {
                throw Issue(ui("音声形式を変換できません"))
            }
            out = buffer
            if reuseOutput { scratch = out }
        }
        var sent = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if sent { status.pointee = .noDataNow; return nil }
            status.pointee = .haveData
            sent = true
            return buffer
        }
        if let error { throw error }
        let peak = time.flatMap { echo?.observe(out,mic:name == "マイク",time:$0) }
        measure(out,peakHint:peak)
        if out.frameLength > 0 { try consume(out,time:time) }
    }
    // The level check uses this base class and never creates a speech analyzer.
    func consume(_ buffer: AVAudioPCMBuffer, time:Double?) throws {}
}

// One recognizer result may span several turns. Prefer word timestamps and
// use the result range when the installed model returns no timed runs.
struct Utterance {
    var text: String
    var start: Double
    var end: Double
    static func split(_ result:SpeechTranscriber.Result) -> [Self] {
        let fallback = Self(text:String(result.text.characters).trimmingCharacters(in:.whitespacesAndNewlines),
                            start:result.range.start.seconds,end:result.range.end.seconds)
        guard result.isFinal, fallback.start.isFinite, fallback.end.isFinite else { return [fallback] }
        var parts = [Self]()
        var text = ""
        var first: Double?
        var last: Double?
        func flush() {
            let clean = text.trimmingCharacters(in:.whitespacesAndNewlines)
            if !clean.isEmpty { parts.append(Self(text:clean,start:first ?? fallback.start,end:last ?? fallback.end)) }
            text = ""; first = nil; last = nil
        }
        for run in result.text.runs {
            let token = String(result.text[run.range].characters)
            if let range = run.audioTimeRange, range.start.seconds.isFinite, range.end.seconds.isFinite {
                let from = range.start.seconds
                if let last, from-last > 0.7 { flush() }
                if first == nil { first = from }
                last = range.end.seconds
            }
            text += token
            if let tail = token.trimmingCharacters(in:.whitespacesAndNewlines).last {
                let spaceAfter = token.last?.isWhitespace == true || result.text.characters[run.range.upperBound...].first?.isWhitespace == true
                if "。！？!?".contains(tail) || (tail == "." && spaceAfter) { flush() }
            }
        }
        flush()
        return parts.isEmpty ? [fallback] : parts
    }
}

final class Channel: AudioFeed {
    let timeline = AudioTimeline()
    var voices: VoiceGroups?
    let analyzer: SpeechAnalyzer
    let module: SpeechTranscriber
    let input = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .bufferingOldest(500))
    var consumer: Task<Void, Never>?
    init(_ name: String, _ module: SpeechTranscriber, _ format: AVAudioFormat) {
        self.module = module
        analyzer = SpeechAnalyzer(modules: [module])
        super.init(name, format)
    }
    func start(_ receive: @escaping Receive, _ failed: @escaping CaptureFailure) async throws {
        try await analyzer.start(inputSequence: input.stream)
        consumer = Task { [module, name, timeline, voices] in
            do {
                for try await result in module.results {
                    for part in Utterance.split(result) {
                        var speaker: String?
                        if let voices, result.isFinal, part.start.isFinite, part.end.isFinite {
                            let pcm = timeline.samples(part.start, min(part.start+10.02,part.end))
                            speaker = try? await voices.label(pcm,source:name)
                        }
                        await receive(name,part.text,result.isFinal,timeline.map(part.start),timeline.map(part.end,end:true),speaker)
                    }
                }
            } catch { await failed(error) }
        }
    }
    override func consume(_ out: AVAudioPCMBuffer, time:Double?) throws {
        timeline.append(out,time:time,keep:voices != nil)
        if case .dropped = input.continuation.yield(AnalyzerInput(buffer: out)) {
            throw Issue(ui("音声処理が追いつきませんでした"))
        }
    }
    func finish() async throws {
        input.continuation.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        await consumer?.value
    }
}

typealias Meter = @MainActor (String, Double) -> Void
typealias CaptureMessage = @MainActor (String) -> Void
typealias CaptureFailure = @MainActor (Error) -> Void

enum SpeechEngine: String, CaseIterable {
    case apple = "Apple標準"
    #if WHISPER
    case whisper = "Whisper Small"
    case turbo = "Whisper Large v3 Turbo"
    #endif
}

protocol CaptureSession: AnyObject {
    func start(mode: Int, language: String, voices: VoiceGroups?, receive: Receive?, meter: @escaping Meter,
               status: @escaping CaptureMessage) async throws
    func stop(discard: Bool) async
}

// Scope observers to the active session. A stale device notification must
// never pause the next recording or reopen a microphone after wake.
final class CaptureInterruptions {
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []

    init(workspace: NotificationCenter, devices: NotificationCenter, engine: AVAudioEngine?,
         notify: @escaping @Sendable (Error) -> Void) {
        let sleep = workspace.addObserver(forName:NSWorkspace.willSleepNotification,object:nil,queue:nil) { _ in
            notify(Issue(ui("Macがスリープに入りました。復帰後に入力を確認して再開してください。")))
        }
        tokens.append((workspace,sleep))
        if let engine {
            let change = devices.addObserver(forName:.AVAudioEngineConfigurationChange,object:engine,queue:nil) { _ in
                notify(Issue(ui("マイクの構成が変わりました。入力を確認して再開してください。")))
            }
            tokens.append((devices,change))
        }
    }
    deinit { for (center,token) in tokens { center.removeObserver(token) } }
}

final class Capture: NSObject, SCStreamOutput, SCStreamDelegate, CaptureSession {
    let queue = DispatchQueue(label: "transcribebar.audio")
    let engine = AVAudioEngine()
    var stream: SCStream?
    var channels = [SCStreamOutputType:AudioFeed]()
    var tapped = false
    private var epoch: Double?
    private var interruptions: CaptureInterruptions?
    private let failureLock = NSLock()
    private var reported = false
    let failed: CaptureFailure
    let recognizer: SpeechEngine
    private let whisperPrompt: String
    private let wantsPreview: @MainActor () -> Bool
    init(recognizer: SpeechEngine = .apple, whisperPrompt: String = "", wantsPreview: @escaping @MainActor () -> Bool = { false }, _ failed: @escaping CaptureFailure) {
        self.recognizer = recognizer
        self.whisperPrompt = whisperPrompt
        self.wantsPreview = wantsPreview
        self.failed = failed
    }
    func start(mode: Int, language: String, voices: VoiceGroups?, receive: Receive?,
               meter: @escaping @MainActor (String, Double)->Void,
               status: @escaping @MainActor (String)->Void) async throws {
        if mode != 2 { await status(ui("マイクの許可を確認中…")) }
        try Task.checkCancellation()
        if mode != 2, !(await AVCaptureDevice.requestAccess(for: .audio)) { throw AudioAccess.microphone }
        // Request the display only for PC audio, before downloading or starting any analyzers.
        let display:SCDisplay?
        if mode == 0 { display = nil }
        else {
            try Task.checkCancellation()
            await status(ui("PC音声の収録許可を確認中…"))
            guard let first = try await SCShareableContent.current.displays.first else {
                throw Issue(ui("PC音声を取得するディスプレイが見つかりません。"))
            }
            display = first
        }
        #if WHISPER
        var decoder: WhisperDecoder?
        if receive != nil && recognizer != .apple {
            await status(ui("Whisperを準備中…"))
            decoder = try await WhisperDecoder.load(language, prompt: whisperPrompt, engine: recognizer)
        }
        #endif
        let echo = mode == 1 && receive != nil ? EchoFilter() : nil
        let filtered: Receive? = receive.map { sink in
            { @MainActor name, text, final, start, end, voice in
                let skip = final && echo?.duplicate(mic:name == "マイク",text:text,start:start,end:end) == true
                // An empty final clears the corresponding partial caption.
                sink(name,skip ? "" : text,final,start,end,voice)
            }
        }
        for type in [SCStreamOutputType.microphone, .audio] {
            if (type == .microphone && mode == 2) || (type == .audio && mode == 0) { continue }
            try Task.checkCancellation()
            let name = type == .audio ? "PC音声" : "マイク"
            let feed: AudioFeed
            if let receive = filtered {
                #if WHISPER
                if let decoder {
                    let output = WhisperOutput(decoder: decoder, name: name, voices: voices, receive: receive)
                    let pipe = try WhisperChannel(output, wantsPreview:wantsPreview, failed: failed)
                    pipe.echo = echo
                    pipe.meter = meter
                    channels[type] = pipe
                    continue
                }
                #endif
                await status(ui("認識モデルを準備中…"))
                let module = try await speechModule(language)
                try Task.checkCancellation()
                await status(ui(name) + ui("の認識を起動中…"))
                guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { throw Issue(ui("認識用の音声形式がありません")) }
                let pipe = Channel(name, module, format)
                pipe.voices = voices
                try await pipe.start(receive, failed)
                feed = pipe
            } else {
                guard let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1) else { throw Issue(ui("音量を確認できません")) }
                feed = AudioFeed(name, format, reuseOutput:true)
            }
            feed.echo = echo
            feed.meter = meter
            channels[type] = feed
        }
        try Task.checkCancellation()
        if mode == 0, let mic = channels[.microphone] {
            await status(ui("マイクを起動中…"))
            try Task.checkCancellation()
            let node = engine.inputNode
            let fmt = node.outputFormat(forBus: 0)
            guard fmt.channelCount > 0, fmt.sampleRate > 0 else { throw Issue(ui("マイクを接続してください")) }
            node.installTap(onBus: 0, bufferSize: 2048, format: fmt) { [weak self] b,_ in
                do { try mic.feed(b) } catch { self?.report(error) }
            }
            tapped = true
            try engine.start()
        } else if let display {
            try Task.checkCancellation()
            await status(ui("PC音声を起動中…"))
            let config = SCStreamConfiguration()
            config.width = 2
            config.height = 2
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            config.capturesAudio = true
            config.captureMicrophone = mode == 1
            config.excludesCurrentProcessAudio = true
            config.channelCount = 1
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let s = SCStream(filter: filter, configuration: config, delegate: self)
            for type in channels.keys { try s.addStreamOutput(self, type: type, sampleHandlerQueue: queue) }
            stream = s
            try Task.checkCancellation()
            try await s.startCapture()
        }
        if receive != nil {
            let workspace = await MainActor.run { NSWorkspace.shared.notificationCenter }
            interruptions = CaptureInterruptions(workspace:workspace,devices:.default,engine:tapped ? engine : nil) { [weak self] error in
                self?.report(error)
            }
        }
    }
    func report(_ error: Error) {
        let first = failureLock.withLock {
            if reported { return false }
            reported = true
            return true
        }
        if first { Task { @MainActor in failed(error) } }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { report(error) }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let channel = channels[type] else { return }
        do { try deliver(sample,to:channel) } catch { report(error) }
    }
    // Both ScreenCaptureKit outputs are delivered on the same serial queue.
    func deliver(_ sample: CMSampleBuffer, to channel:AudioFeed) throws {
        let pts = sample.presentationTimeStamp.seconds
        if pts.isFinite && epoch == nil { epoch = pts }
        let relative = epoch.map { max(0,pts-$0) }
        try channel.feed(sample,time:pts.isFinite ? relative : nil)
    }
    func stop(discard: Bool = false) async {
        interruptions = nil
        if tapped { engine.stop(); engine.inputNode.removeTap(onBus: 0) }
        if let stream {
            try? await stream.stopCapture()
            // Drain queued audio before finalizing the recognizers.
            await withCheckedContinuation { done in queue.async { done.resume() } }
            self.stream = nil
        }
        #if WHISPER
        for case let pipe as WhisperChannel in channels.values { await pipe.finish(discard: discard) }
        #endif
        for case let channel as Channel in channels.values {
            if discard {
                channel.input.continuation.finish()
                channel.consumer?.cancel()
                await channel.analyzer.cancelAndFinishNow()
                continue
            }
            do { try await channel.finish() } catch { report(error) }
        }
    }
}

func speechModule(_ language: String) async throws -> SpeechTranscriber {
    guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
        throw Issue(ui("このMacで選択した言語を認識できません"))
    }
    let module = SpeechTranscriber(locale: locale, preset: .timeIndexedProgressiveTranscription)
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
        try await request.downloadAndInstall()
    }
    return module
}

func transcribeFile(_ url: URL, language: String, voices: VoiceGroups? = nil,
                    recognizer: SpeechEngine = .apple, whisperPrompt: String = "", receive: @escaping Receive) async throws {
    #if WHISPER
    if recognizer != .apple {
        let decoder = try await WhisperDecoder.load(language, prompt: whisperPrompt, engine: recognizer)
        try await WhisperOutput(decoder: decoder, name: "録音", voices: voices, receive: receive).transcribe(url)
        return
    }
    #endif
    let file = try AVAudioFile(forReading: url)
    let reference = voices == nil ? nil : try AVAudioFile(forReading:url)
    let module = try await speechModule(language)
    try Task.checkCancellation()
    let analyzer = SpeechAnalyzer(modules: [module])
    try await withTaskCancellationHandler {
        try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
        for try await result in module.results {
            try Task.checkCancellation()
            for part in Utterance.split(result) {
                var speaker: String?
                if let voices, let reference, result.isFinal, part.start.isFinite, part.end.isFinite,
                   let samples = try? AudioTimeline.read(reference,part.start,part.end) {
                    speaker = try? await voices.label(samples,source:"録音")
                }
                try Task.checkCancellation()
                await receive("録音",part.text,result.isFinal,part.start,part.end,speaker)
            }
        }
    } onCancel: {
        Task { await analyzer.cancelAndFinishNow() }
    }
}
