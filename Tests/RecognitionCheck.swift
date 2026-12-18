import AVFoundation
import Foundation

@main struct TestRecognition {
    @MainActor static func main() async throws {
        let suite = "SpeechTest." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let root = FileManager.default.temporaryDirectory.appending(path:suite)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer {
            defaults.removePersistentDomain(forName:suite)
            try? FileManager.default.removeItem(at:root)
        }
        let rules = [Correction(from:"API",to:"API連携"), Correction(from:"APIテスト",to:"検証"),
                     Correction(from:"検証",to:"再変換"),Correction(from:"火曜日",to:"火曜（決定）")]
        let lexicon = Glossary(rules)
        precondition(lexicon.apply("apiとAPIテスト及びRAPID") == "API連携と検証及びRAPID")
        let options = RecognitionOptions(defaults)
        options.save(rules,enabled:true,speakers:true)
        precondition(RecognitionOptions(defaults).rules == rules)
        let clock = AudioTimeline()
        let format = AVAudioFormat(standardFormatWithSampleRate:16000,channels:1)!
        let pcm = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:16000)!
        pcm.frameLength = 16000
        clock.append(pcm,time:0.25,keep:false)
        clock.append(pcm,time:1.25,keep:false)
        clock.append(pcm,time:5.25,keep:false)
        precondition(clock.map(2,end:true) == 2.25 && clock.map(2) == 5.25 && clock.samples(0,2).isEmpty)
        print("Dictionary, time offsets and gaps OK")
        if CommandLine.arguments.count < 4 { return }
        let package = root.appending(path:SpeakerModel.name)
        if CommandLine.arguments[1] == "--download" { try await SpeakerModel.install(at:package) }
        else { try FileManager.default.copyItem(at:URL(fileURLWithPath:CommandLine.arguments[1]),to:package) }
        let mix = root.appending(path:"mix.wav")
        do {
            let output = try AVAudioFile(forWriting:mix, settings:format.settings)
            for file in [2,3,2] {
                let source = try AVAudioFile(forReading:URL(fileURLWithPath:CommandLine.arguments[file]))
                let audio = try AudioTimeline.read(source,0,10)
                let buf = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(audio.count+16000))!
                buf.frameLength = buf.frameCapacity
                buf.floatChannelData![0].update(repeating:0,count:Int(buf.frameLength))
                buf.floatChannelData![0].update(from:audio,count:audio.count)
                try output.write(from:buf)
            }
        }
        let path = root.appending(path:"test.json")
        let s = Store(path:path)
        s.options = options
        s.modelLocation = package
        await s.start("話者テスト",file:mix)
        for _ in 0..<600 where s.busy { try await Task.sleep(for:.milliseconds(100)) }
        guard s.error.isEmpty && !s.busy else { throw Issue("認識失敗 " + s.error) }
        let lines = s.current.speech
        for l in lines { print(l.seconds,l.end ?? 0,l.displaySource,l.text) }
        let ids = lines.compactMap(\.voiceID)
        guard let first = ids.first, ids.last == first, Set(ids).count == 2 else { throw Issue("Two-voice test failed") }
        guard let corrected = lines.first(where:{ $0.recognizedText?.contains("火曜日") == true }) else { throw Issue("Missing original") }
        precondition(corrected.text.contains("火曜（決定）"))
        precondition(lines[1].seconds > lines[0].seconds)
        s.setSpeaker(corrected,name:"サンプル担当",group:true)
        await s.flush()
        let saved = Store(path:path).current
        precondition(saved.lines.filter { $0.voiceID == first }.allSatisfy { $0.speaker == "サンプル担当" })
        precondition(saved.lines.filter { $0.voiceID != first }.allSatisfy { $0.speaker == nil })
        for format in Output.allCases {
            let text = try saved.output(format)
            precondition(text.contains("サンプル担当") == (format != .ai))
            precondition(text.contains("火曜（決定）") && !text.contains("火曜日"))
        }
        print("A-B-A speech, corrected transcript, speaker rename, persistence and exports OK")
    }
}
