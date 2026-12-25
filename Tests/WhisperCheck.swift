import AVFoundation

@main struct WhisperCheck {
    static func clean(_ input: String) -> [Character] { input.filter { $0.isLetter || $0.isNumber }.map { $0 } }
    static func edits(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for (i,x) in a.enumerated() {
            var next = [i+1]
            for (j,y) in b.enumerated() {
                next.append(min(row[j+1]+1, next[j]+1, row[j]+(x == y ? 0 : 1)))
            }
            row = next
        }
        return row[b.count]
    }
    @MainActor static func main() async throws {
        let mode = Array(CommandLine.arguments.dropFirst())
        guard mode.isEmpty || mode == ["--whisper-only"] || mode == ["--summary-only"] else {
            throw Issue("Usage: check [--whisper-only | --summary-only]")
        }
        let whisperOnly = mode == ["--whisper-only"]
        let summaryOnly = mode == ["--summary-only"]
        let root = URL.currentDirectory().appending(path: "build")
        let clips = [
            ("whisper/sample","次回の会議は火曜日に決定しました。月曜日までに資料を作成します。"),
            ("whisper/remote","金曜日の午後に資料を提出します。次の打ち合わせはいつですか。"),
            ("whisper/third","新製品の発売日は来週の水曜日です。問い合わせの担当者はまだ決まっていません。"),
            ("whisper/fourth","開発チームと営業チームで進捗を確認してから、予算の見直しについて相談しましょう。"),
            ("whisper/fast","四半期ごとの売上高と営業利益を集計して、経営企画部に提出してください。"),
            ("whisper/terms","見積書の有効期限と発注書の送付先は、経理担当の佐藤さんに確認中です。")
        ]
        let folder = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let path = folder.appending(path:"meetings.json")
        let suite = "Preferences." + UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName:suite) }
        let store = Store(path:path,defaults:UserDefaults(suiteName:suite)!)
        store.options = RecognitionOptions(UserDefaults(suiteName:UUID().uuidString)!)
        precondition(store.recognizer == .apple)
        store.recognizer = .whisper
        if whisperOnly { store.ai.available = { false } }
        if summaryOnly && !store.aiAvailable { throw Issue("Apple Intelligence unavailable") }
        let summarize = store.ai.summarize
        store.ai.summarize = { mode, previous, lines in
            do { return try await summarize(mode, previous, lines) }
            catch {
                let cause = error as NSError
                let message = "Summary failed: \(type(of:error)) (\(cause.domain) \(cause.code))\n"
                FileHandle.standardError.write(Data(message.utf8))
                throw error
            }
        }
        await store.start("Whisperテスト",file:root.appending(path:clips[0].0 + ".aiff"))
        for _ in 0..<900 where store.busy || store.summarizing { try await Task.sleep(for:.milliseconds(100)) }
        await store.flush()
        guard store.error.isEmpty && !store.busy && !store.summarizing else { throw Issue(store.error) }
        let saved = Store(path:path).current
        print("Saved transcript", saved.transcript, saved.summary)
        precondition(saved.speech.count == 2 && saved.speech.first?.kind == .decision && saved.open.count == 1)
        precondition(saved.speech[1].seconds > saved.speech[0].seconds)
        if summaryOnly || store.aiAvailable {
            guard let quotes = saved.summaryQuotes, !quotes.isEmpty else { throw Issue(store.summaryProblem?.message ?? "Missing quotes") }
            precondition(quotes.contains { $0.section == 1 })
            precondition(quotes.allSatisfy { quote in saved.lines.contains { $0.id == quote.id && $0.text == quote.text } })
            print("Summary quotes verified")
        } else {
            print(whisperOnly ? "Whisper only: AI and Apple Speech disabled" : "Apple Intelligence unavailable; summary not tested")
        }
        if summaryOnly { return }
        let queue = WhisperBacklog()
        precondition(queue.canPreview && queue.reserve(4800) && !queue.canPreview)
        queue.consumed(4800)
        precondition(queue.canPreview)
        queue.finish()
        precondition(!queue.canPreview)
        let previewFrame = Array(repeating:Float(0.15),count:1600)
        var liveWindow = WhisperWindow(file:false)
        var fileWindow = WhisperWindow(file:true)
        var checkpoints = [Int]()
        for step in 1...80 {
            let chunks = liveWindow.append(previewFrame)
            if let (offset,pcm) = liveWindow.preview() {
                precondition(offset == 0 && pcm.count == step * previewFrame.count)
                checkpoints.append(pcm.count)
            }
            precondition(liveWindow.preview() == nil)
            precondition(fileWindow.append(previewFrame).isEmpty && fileWindow.preview() == nil)
            if step == 80 {
                precondition(chunks.count == 1 && chunks[0].1 == Array(repeating:Float(0.15),count:128000))
            } else { precondition(chunks.isEmpty) }
        }
        precondition(checkpoints == [38400,83200])
        _ = liveWindow.append(Array(repeating:Float(0.15),count:38400))
        precondition(liveWindow.preview()?.0 == 8)
        precondition(liveWindow.append([],finish:true).first?.1.count == 38400)
        _ = liveWindow.append(Array(repeating:Float(0.15),count:35200))
        _ = liveWindow.append(Array(repeating:Float.zero,count:3200))
        precondition(liveWindow.preview() == nil)
        let backlog = WhisperBacklog()
        precondition(backlog.reserve(16000*19))
        backlog.consumed(16000)
        precondition(backlog.reserve(32000) && !backlog.reserve(1))
        backlog.consumed(32000)
        precondition(!backlog.reserve(320))
        // Accelerated three-hour stream. Validate accounting across every cut
        // without holding hours of PCM or running inference on repeated audio.
        var longWindow = WhisperWindow(file:false)
        let second = Array(repeating:Float(0.1),count:16000)
        let pauseSecond = Array(repeating:Float.zero,count:16000)
        var processed = 0
        let duration = 3*3600
        for i in 0..<duration {
            let frames = i % 13 == 0 ? pauseSecond : second
            for (offset,block) in longWindow.append(frames,finish:i == duration-1) {
                precondition(offset == Double(processed)/16000 && block.count <= 8*16000)
                processed += block.count
            }
            precondition((i+1)*16000 - processed < 8*16000)
        }
        precondition(processed == duration*16000)
        print("Three-hour window timeline and bounded backlog OK",processed)
        var window = WhisperWindow(file: false)
        let signal = [Float](repeating: 0.1, count: 16000 * 9) + [Float](repeating: 0, count: 18000)
        var chunks = window.append(signal)
        chunks += window.append([], finish: true)
        precondition(chunks.count == 3 && chunks[1].0 == 8 && chunks.flatMap { $0.1 } == signal)
        let decoder = try await WhisperDecoder.load("ja-JP", model: root.appending(path:"whisper/" + WhisperDecoder.modelName))
        let empty = try await decoder.recognize([Float](repeating: 0, count: 32000))
        precondition(empty.isEmpty)
        // Short pauses immediately before the deadline should win over a cut
        // inside the next phrase, including when audio arrives in small buffers.
        for (file, limit) in [(false,8),(true,24)] {
            let pause = (limit * 16000) - 9600
            let samples = [Float](repeating:0.05,count:pause)
                + [Float](repeating:0,count:3200) + [Float](repeating:0.1,count:18000)
            var split = WhisperWindow(file:file)
            var separated = [(Double,[Float])]()
            for start in stride(from:0,to:samples.count,by:677) {
                separated += split.append(Array(samples[start..<min(samples.count,start+677)]))
            }
            separated += split.append([],finish:true)
            precondition(separated[0].1.count == pause+1600)
            precondition(separated[1].0 == Double(pause+1600)/16000)
            precondition(separated.flatMap { $0.1 } == samples)
        }

        func fixture(_ name: String) throws -> [Float] {
            let file = try AVAudioFile(forReading:root.appending(path:name + ".aiff"))
            let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:UInt32(file.length))!
            try file.read(into:buffer)
            let pcm = AudioTimeline.mono(buffer)
            let first = pcm.firstIndex { abs($0) > 0.007 }!
            let last = pcm.lastIndex { abs($0) > 0.007 }!
            return Array(pcm[max(0,first-320)...min(pcm.count-1,last+320)])
        }
        var click = [Float](repeating:0,count:32000)
        click[15999] = 0.7
        click[16000] = -0.6
        let hum = (0..<32000).map { Float(0.004 * sin(Double($0) * 2 * Double.pi * 60 / 16000)) }
        let tone = (0..<32000).map { Float(0.035 * sin(Double($0) * 2 * Double.pi * 440 / 16000)) }
        var seed: UInt32 = 19
        let noise: [Float] = (0..<32000).map { _ in
            seed = seed &* 1664525 &+ 1013904223
            return (Float(seed)/Float(UInt32.max)-0.5)*0.03
        }
        let padding = [Float](repeating:0,count:4731)
        let floor = (0..<4731).map { Float(0.00018 * sin(Double($0)*0.2)) }
        var faint = (0..<32000).map { Float(0.00045 * sin(Double($0))) }
        faint[500] = 0.6
        for signal in [floor+tone+floor, floor+noise+floor, faint] {
            precondition(!WhisperDecoder.hasActivity(signal))
            let rejected = try await decoder.recognize(signal)
            precondition(rejected.isEmpty)
        }
        let reply = Utterance(text:"はい。",start:0,end:0.25)
        let repeated = Utterance(text:reply.text,start:0.25,end:0.5)
        let other = Utterance(text:"了解です。",start:0.5,end:0.75)
        let voice = try fixture(clips[0].0)
        let peak = voice.indices.max(by:{ abs(voice[$0]) < abs(voice[$1]) })!
        let begin = min(max(0,peak-2000),voice.count-4000)
        let brief = Array(voice[begin..<(begin+4000)])
        precondition(WhisperDecoder.hasActivity(brief))
        let filtered = WhisperDecoder.removingSilentRepeats([reply,reply,repeated,other],samples:brief+floor+padding)
        precondition(filtered.map(\.text) == [reply.text,other.text] && filtered.last?.start == other.start)
        let genuine = WhisperDecoder.removingSilentRepeats([reply,repeated],samples:brief+brief)
        precondition(genuine.count == 2 && genuine.last?.start == repeated.start)
        print("Noise floor, click, silent repeats and short voiced repeats OK")
        for steady in [tone,noise] {
            for padded in [steady+padding, padding+steady, padding+steady+padding] {
                precondition(!WhisperDecoder.hasActivity(padded))
            }
        }
        // A low-frequency bed must not force a split inside the next word.
        for seconds in [8,24] {
            let gap = seconds * 16000 - 9600
            var input = [Float](repeating:0.1,count:seconds*16000+8000)
            for i in gap..<(gap+3200) {
                input[i] = Float(0.008 * sin(Double(i) * 2 * Double.pi * 60 / 16000))
            }
            var window = WhisperWindow(file:seconds == 24)
            let blocks = window.append(input,finish:true)
            precondition(blocks.count == 2 && blocks.flatMap { $0.1 } == input)
            precondition(abs(blocks[0].1.count - gap - 1600) <= 320)
            precondition(blocks[1].0 == Double(blocks[0].1.count)/16000)
        }
        let offset = [Float](repeating:0.004,count:32000)
        let quiet = try fixture(clips[0].0).map { $0 * 0.025 }
        for (name, audio) in [("tone",tone),("noise",noise),("click",click),("hum",hum),("offset",offset),("quiet speech",quiet)] {
            let result = try await decoder.recognize(audio).map(\.text).joined()
            print("Acoustic check",name,"=>",result)
            if name == "quiet speech" {
                precondition(result.contains("火曜") && result.contains("月曜"))
            } else {
                precondition(!WhisperDecoder.hasActivity(audio) && result.isEmpty)
            }
        }
        let before = try fixture(clips[3].0)
        let after = try fixture(clips[4].0)
        let reference = clean(clips[3].1 + clips[4].1)
        var fixedErrors = 0
        var pauseErrors = 0
        for gapEnds in [7.58,7.67,7.76] {
            let start = Int(gapEnds * 16000) - before.count - 3200
            precondition(start >= 0)
            let pcm = [Float](repeating:0,count:start) + before + [Float](repeating:0,count:3200) + after
            let fixed = [Array(pcm[..<128000]),Array(pcm[128000...])]
            var splitter = WhisperWindow(file:false)
            let adaptive = splitter.append(pcm,finish:true)
            var old = ""
            var updated = ""
            for block in fixed { old += try await decoder.recognize(block).map(\.text).joined() }
            for (_,block) in adaptive { updated += try await decoder.recognize(block).map(\.text).joined() }
            let oldCount = edits(reference,clean(old))
            let updatedCount = edits(reference,clean(updated))
            fixedErrors += oldCount
            pauseErrors += updatedCount
            print("Boundary comparison",gapEnds,oldCount,updatedCount,old,updated)
        }
        precondition(pauseErrors <= fixedErrors)
        print("Boundary errors",fixedErrors,"→",pauseErrors,"out of",reference.count * 3,"characters")

        var errors = [Error]()
        var live = [String:String]()
        var feeds = [WhisperChannel]()
        for (index, name) in ["マイク","PC音声"].enumerated() {
            let output = WhisperOutput(decoder: decoder, name: name, voices: nil) { source, text, final, start, end, _ in
                precondition(final && start >= Double(index) && end > start)
                live[source,default: ""] += text
            }
            let feed = try WhisperChannel(output) { errors.append($0) }
            feeds.append(feed)
            let file = try AVAudioFile(forReading: root.appending(path: clips[index].0+".aiff"))
            let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:1024)!
            while file.framePosition < file.length {
                let time = Double(index) + Double(file.framePosition)/file.processingFormat.sampleRate
                try file.read(into:buffer)
                try feed.feed(buffer, time: time)
            }
        }
        for feed in feeds { await feed.finish(discard:false) }
        print("Live feeds:",live)
        precondition(errors.count == 0 && live["マイク"]?.contains("火曜") == true && live["PC音声"]?.contains("金曜") == true)
        let terms = ["Notion","Figma","Kubernetes","Terraform"]
        let hints = Glossary(terms.map { Correction(from:$0,to:$0) },englishTerms:true).whisperPrompt
        for name in ["mixed","remote"] {
            var result = ""
            try await transcribeFile(root.appending(path:"whisper/\(name).aiff"), language:"ja-JP",
                                     recognizer:.whisper, whisperPrompt:hints) { _,text,final,_,_,_ in
                if final { result += text }
            }
            print("Whisper with hints",name,result)
            precondition(!result.isEmpty)
            if name == "mixed" {
                precondition(result.contains("Notion") && result.contains("Figma"))
            } else {
                precondition(!terms.contains(where: { result.localizedCaseInsensitiveContains($0) }))
            }
        }
        for engine in (whisperOnly ? [SpeechEngine.whisper] : [.whisper, .apple]) {
            var total = 0, distance = 0
            for (name,expected) in clips {
                let url = root.appending(path: name + ".aiff")
                var result = ""
                try await transcribeFile(url, language:"ja-JP", recognizer:engine) { _,text,final,start,end,_ in
                    if final {
                        precondition(start >= 0 && end > start)
                        result += text
                    }
                }
                precondition(!result.isEmpty)
                let count = edits(clean(expected), clean(result))
                print(engine.rawValue, name, count, result)
                total += clean(expected).count
                distance += count
            }
            print(engine.rawValue,"edits",distance,"reference characters",total)
        }
    }
}
