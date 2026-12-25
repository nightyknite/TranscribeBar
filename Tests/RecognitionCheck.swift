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
        precondition(options.glossary(for:"ja-JP").apply("スラック") == "スラック")
        options.save(rules,enabled:true,speakers:true,englishTerms:true)
        let restored = RecognitionOptions(defaults)
        let mixed = restored.glossary(for:"ja-JP")
        precondition(restored.glossary(for:"en-US").apply("github") == "github")
        precondition(mixed.apply("💡チャット GPTとオープン　AIのapi") == "💡ChatGPTとOpenAIのAPI連携")
        precondition(mixed.apply("Googleミートとマイクロソフトチームズでgithubを共有") == "Google MeetとMicrosoft TeamsでGitHubを共有")
        precondition(mixed.apply("ノーションとフィグマ、Googleドライブ") == "NotionとFigma、Google Drive")
        precondition(mixed.apply("ジャバ スクリプトとタイプスクリプト、ピー ディー エフ") == "JavaScriptとTypeScript、PDF")
        precondition(mixed.apply("Java Scriptとtype script、グーグルドライブ") == "JavaScriptとTypeScript、Google Drive")
        precondition(Glossary([Correction(from:"フィグマ",to:"デザイン")],englishTerms:true).apply("フィグマ") == "デザイン")
        let widths = Glossary(englishTerms:true)
        let ambiguous = "ノーション2 技術録を残して、フィグまでデザインを確認します。"
        precondition(widths.apply(ambiguous) == "Notionに技術録を残して、Figmaでデザインを確認します。")
        precondition(Glossary().apply(ambiguous) == ambiguous)
        precondition(widths.apply("ノーション２　メモを保存し、フィグまで画面設計") == "Notionにメモを保存し、Figmaで画面設計")
        precondition(widths.apply("ノーション2件とノーション2.0、ノーション2 資料を読む") == "Notion2件とNotion2.0、Notion2 資料を読む")
        let untouched = "Notion2 議事録を残す、フィグまで、コンフィグまでデザインを戻す、フィグまでの距離"
        precondition(widths.apply(untouched) == untouched)
        let priority = Glossary([Correction(from:"ノーション2",to:"社内Wiki"), Correction(from:"フィグまで",to:"図まで")],englishTerms:true)
        precondition(priority.apply(ambiguous) == "社内Wiki 技術録を残して、図までデザインを確認します。")
        let spellings = "ＡＰＩ、Ｐ Ｄ Ｆ、ＣＳＶ、Ａ Ｗ Ｓ、Ｇｉｔ Ｈｕｂ、Ｏｐｅｎ ＡＩ、チャット Ｇ Ｐ Ｔ、ｓ３、P D F、C S V、a p i、A W S"
        precondition(widths.apply(spellings) == "API、PDF、CSV、AWS、GitHub、OpenAI、ChatGPT、S3、PDF、CSV、API、AWS")
        precondition(Glossary().apply(spellings) == spellings)
        let customWidth = Glossary([Correction(from:"ＡＰＩ",to:"社内API")],englishTerms:true)
        precondition(customWidth.apply("💡ＡＰＩとＰＤＦ（３件）") == "💡社内APIとPDF（３件）")
        let identifiers = "ＸＡＰＩ、ＡＰＩ２、my＿API、ＰＤＦｓ、A P I_test、P D\nF、￥１２３"
        precondition(widths.apply(identifiers) == identifiers)
        let unchanged = "スラックスとズームイン、RAPID、my_api、S30、バイソン、スリー、フィグマート、PDFs、my_notion、JavaScriptCore、ドライブ"
        precondition(Glossary(englishTerms:true).apply(unchanged) == unchanged)
        let custom = Glossary([Correction(from:"スラック",to:"ギットハブ"), Correction(from:"ミート",to:"会議")],englishTerms:true)
        precondition(custom.apply("ズームとスラックとGoogleミートとパイソン") == "ZoomとギットハブとGoogle会議とPython")
        options.save(rules,enabled:false,speakers:false,englishTerms:true)
        precondition(options.glossary(for:"ja-JP").apply("apiとドッカー") == "APIとDocker")
        precondition(RecognitionOptions(defaults).rules == rules)
        let terms = ["Notion","notion","日本語","Figma","123","A","a\nb","<|endoftext|>",
                     String(repeating:"x",count:33),"Visual Studio Code","C++","Docker"]
        let hints = terms.map { Correction(from:"読み方",to:$0) }
        options.save(hints,enabled:true,speakers:false,englishTerms:true)
        precondition(options.glossary(for:"ja-JP").whisperPrompt == "Notion, Figma, Visual Studio Code, C++")
        precondition(options.glossary(for:"en-US").whisperPrompt.isEmpty)
        options.enabled = false
        precondition(options.glossary(for:"ja-JP").whisperPrompt.isEmpty)
        options.enabled = true
        options.englishTerms = false
        precondition(options.glossary(for:"ja-JP").whisperPrompt.isEmpty)
        let clock = AudioTimeline()
        let format = AVAudioFormat(standardFormatWithSampleRate:16000,channels:1)!
        let pcm = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:16000)!
        pcm.frameLength = 16000
        clock.append(pcm,time:0.25,keep:false)
        clock.append(pcm,time:1.25,keep:false)
        clock.append(pcm,time:5.25,keep:false)
        precondition(clock.map(2,end:true) == 2.25 && clock.map(2) == 5.25 && clock.samples(0,2).isEmpty)
        print("Dictionary, time offsets and gaps OK")
        let pulse = (0..<32000).map { Float($0.isMultiple(of:2) ? 0.02 : -0.02) }
        let silence = [Float](repeating:0,count:16000)
        let short = SpeakerSample(silence + pulse.prefix(12800) + silence, length:160320)
        precondition(SpeakerSample(silence + [0.1] + silence,length:160320) == nil)
        precondition(short?.canEnroll == false && short?.waveform.count == 14080)
        precondition(SpeakerSample(silence + pulse + silence,length:160320)?.canEnroll == true)
        var clusters = SpeakerClusters()
        precondition(clusters.label([1,0,0],source:"マイク",canEnroll:false) == nil)
        precondition(clusters.label([1,0,0],source:"マイク",canEnroll:true) == "話者A")
        precondition(clusters.label([0.42,0.91,0],source:"マイク",canEnroll:true) == nil)
        precondition(clusters.label([0,1,0],source:"マイク",canEnroll:true) == "話者B")
        precondition(clusters.label([0.70,0.71,0],source:"マイク",canEnroll:true) == nil)
        precondition(clusters.label([1,0,0],source:"マイク",canEnroll:false) == "話者A")
        precondition(clusters.label([1,0,0],source:"PC音声",canEnroll:true) == "話者C")
        precondition(clusters.label([.nan,0,0],source:"マイク",canEnroll:true) == nil)
        let legacy = Line(source:"マイク",seconds:0,text:"発言",voiceID:"話者A",speaker:"名前")
        precondition(legacy.protectedSpeaker)
        precondition(!legacy.sameVoice(as:Line(source:"PC音声",seconds:0,text:"発言",voiceID:"話者A")))
        var pitched = SpeakerClusters()
        precondition(pitched.label([1,0],source:"録音",canEnroll:true,pitch:100) == "話者A")
        precondition(pitched.label([0.6,0.8],source:"録音",canEnroll:true,pitch:210) == "話者B")
        precondition(pitched.label([1,0],source:"録音",canEnroll:true,pitch:210) == "話者A")
        precondition(SpeakerSample(pulse.map { $0 * 0.2 },length:160320) == nil)
        print("Speech duration, ambiguous labels, short turns and source isolation OK")
        if CommandLine.arguments.count < 4 { return }
        let package = root.appending(path:SpeakerModel.name)
        if CommandLine.arguments[1] == "--download" { try await SpeakerModel.install(at:package) }
        else { try FileManager.default.copyItem(at:URL(fileURLWithPath:CommandLine.arguments[1]),to:package) }
        if CommandLine.arguments.count > 4 {
            let voices = try await VoiceGroups.load(from:package)
            var labels = [String?]()
            for (index, argument) in CommandLine.arguments[2...4].enumerated() {
                let source = try AVAudioFile(forReading:URL(fileURLWithPath:argument))
                let waveform = try AudioTimeline.read(source,0,10)
                let audio = index == 2 ? silence + waveform.map { $0 * 0.55 } + silence : waveform
                labels.append(try await voices.label(audio,source:"録音"))
            }
            print("Distinct phrases, quieter return and silence padding:",labels)
            precondition(labels[0] != nil && labels[1] != nil && labels[0] != labels[1] && labels[0] == labels[2])
        }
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
        options.save(rules,enabled:true,speakers:true,englishTerms:false)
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
        let other = lines.last(where: { $0.voiceID == first && $0.id != corrected.id })!
        s.setSpeaker(other,name:"個別",group:false)
        await s.flush()
        let reopened = Store(path:path)
        reopened.setSpeaker(corrected,name:"変更後",group:true)
        precondition(reopened.current.lines.first(where: { $0.id == other.id })?.speaker == "個別")
        precondition(reopened.current.lines.first(where: { $0.id == corrected.id })?.speaker == "変更後")
        reopened.setSpeaker(corrected,name:"全員",group:true,includeIndividual:true)
        await reopened.flush()
        precondition(Store(path:path).current.lines.filter { $0.voiceID == first }.allSatisfy { $0.speaker == "全員" && !$0.protectedSpeaker })
        print("A-B-A speech, corrected transcript, speaker rename, persistence and exports OK")
    }
}
