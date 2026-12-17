import AVFoundation
import ScreenCaptureKit
import Speech

struct Issue: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}

typealias Receive = @MainActor (String, String, Bool, Double, Double) -> Void

// Each input owns a converter and is fed from one serial callback queue.
final class Channel {
    let name: String
    let format: AVAudioFormat
    let analyzer: SpeechAnalyzer
    let module: SpeechTranscriber
    let input = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .bufferingNewest(500))
    var consumer: Task<Void, Never>?
    var converter: AVAudioConverter?
    var meter: (@MainActor (String,Double)->Void)?
    private var peak = 0.0
    private var frames = 0
    private func measure(_ pcm: AVAudioPCMBuffer) {
        guard let meter else { return }
        let n = Int(pcm.frameLength)
        if let samples = pcm.int16ChannelData?[0] {
            for i in 0..<n { peak = max(peak,abs(Double(samples[i]))/32768) }
        } else if let samples = pcm.floatChannelData?[0] {
            for i in 0..<n { peak = max(peak,abs(Double(samples[i]))) }
        }
        frames += n
        if Double(frames) >= format.sampleRate * 0.1 {
            let value = min(1,max(0,1+log10(max(peak,0.001))/3))
            Task { @MainActor [name] in meter(name,value) }
            frames = 0
            peak = 0
        }
    }
    init(_ name: String, _ module: SpeechTranscriber, _ format: AVAudioFormat) {
        self.name = name
        self.module = module
        self.format = format
        analyzer = SpeechAnalyzer(modules: [module])
    }
    func start(_ receive: @escaping Receive, _ failed: @escaping @MainActor (String)->Void) async throws {
        try await analyzer.start(inputSequence: input.stream)
        consumer = Task { [module, name] in
            do {
                for try await result in module.results {
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    await receive(name, text, result.isFinal, result.range.start.seconds, result.range.end.seconds)
                }
            } catch { await failed(error.localizedDescription) }
        }
    }
    func feed(_ sample: CMSampleBuffer) throws {
        guard sample.isValid, sample.dataReadiness == .ready, sample.numSamples > 0,
              let description = sample.formatDescription else { return }
        let fmt = AVAudioFormat(cmAudioFormatDescription: description)
        try sample.withAudioBufferList { list, _ in
            guard let pcm = AVAudioPCMBuffer(pcmFormat: fmt, bufferListNoCopy: list.unsafePointer),
                  pcm.frameCapacity >= sample.numSamples else { throw Issue("音声を読み取れません") }
            pcm.frameLength = AVAudioFrameCount(sample.numSamples)
            try feed(pcm)
        }
    }
    func feed(_ buffer: AVAudioPCMBuffer) throws {
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
        }
        let count = ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate)
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(count)+32) else { throw Issue("音声形式を変換できません") }
        var sent = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if sent { status.pointee = .noDataNow; return nil }
            status.pointee = .haveData
            sent = true
            return buffer
        }
        if let error { throw error }
        measure(out)
        if out.frameLength > 0, case .dropped = input.continuation.yield(AnalyzerInput(buffer: out)) {
            throw Issue("音声処理が追いつきませんでした")
        }
    }
    func finish() async throws {
        input.continuation.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        await consumer?.value
    }
}

final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    let queue = DispatchQueue(label: "transcribebar.audio")
    let engine = AVAudioEngine()
    var stream: SCStream?
    var channels = [SCStreamOutputType:Channel]()
    var tapped = false
    let failed: @MainActor (String)->Void
    init(_ failed: @escaping @MainActor (String)->Void) { self.failed = failed }
    func start(mode: Int, language: String, receive: @escaping Receive,
               meter: @escaping @MainActor (String, Double)->Void,
               status: @escaping @MainActor (String)->Void) async throws {
        if mode != 2 { await status("マイクの許可を確認中…") }
        try Task.checkCancellation()
        if mode != 2, !(await AVCaptureDevice.requestAccess(for: .audio)) { throw Issue("システム設定でマイクを許可してください") }
        for type in [SCStreamOutputType.microphone, .audio] {
            if (type == .microphone && mode == 2) || (type == .audio && mode == 0) { continue }
            try Task.checkCancellation()
            await status("認識モデルを準備中…")
            let module = try await speechModule(language)
            try Task.checkCancellation()
            await status(type == .audio ? "PC音声の認識を起動中…" : "マイクの認識を起動中…")
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { throw Issue("認識用の音声形式がありません") }
            let pipe = Channel(type == .audio ? "PC音声" : "マイク", module, format)
            pipe.meter = meter
            try await pipe.start(receive, failed)
            channels[type] = pipe
        }
        try Task.checkCancellation()
        if mode == 0, let mic = channels[.microphone] {
            await status("マイクを起動中…")
            try Task.checkCancellation()
            let node = engine.inputNode
            let fmt = node.outputFormat(forBus: 0)
            guard fmt.channelCount > 0, fmt.sampleRate > 0 else { throw Issue("マイクを接続してください") }
            node.installTap(onBus: 0, bufferSize: 2048, format: fmt) { [weak self] b,_ in
                do { try mic.feed(b) } catch { self?.report(error) }
            }
            tapped = true
            try engine.start()
        } else {
            await status("画面収録の許可を確認中…")
            try Task.checkCancellation()
            guard let display = try await SCShareableContent.current.displays.first else { throw Issue("画面収録の権限を確認してください") }
            try Task.checkCancellation()
            await status("PC音声を起動中…")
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
    }
    func report(_ error: Error) { Task { @MainActor in failed(error.localizedDescription) } }
    func stream(_ stream: SCStream, didStopWithError error: Error) { report(error) }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let channel = channels[type] else { return }
        do { try channel.feed(sample) } catch { report(error) }
    }
    func stop(discard: Bool = false) async {
        if tapped { engine.stop(); engine.inputNode.removeTap(onBus: 0) }
        if let stream { try? await stream.stopCapture() }
        for channel in channels.values {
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
        throw Issue("このMacで選択した言語を認識できません")
    }
    let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
        try await request.downloadAndInstall()
    }
    return module
}

func transcribeFile(_ url: URL, language: String, receive: @escaping Receive) async throws {
    let file = try AVAudioFile(forReading: url)
    let module = try await speechModule(language)
    try Task.checkCancellation()
    let analyzer = SpeechAnalyzer(modules: [module])
    try await withTaskCancellationHandler {
        try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
        for try await result in module.results {
            try Task.checkCancellation()
            let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            await receive("録音", text, result.isFinal, result.range.start.seconds, result.range.end.seconds)
        }
    } onCancel: {
        Task { await analyzer.cancelAndFinishNow() }
    }
}
