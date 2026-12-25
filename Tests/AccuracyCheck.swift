import AVFoundation

@main struct AccuracyCheck {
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
    static func matches(_ term:String, in text:String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for:term)
        return text.range(of:"(?<![A-Za-z0-9_])" + escaped + "(?![A-Za-z0-9_])", options:.regularExpression) != nil
    }
    static func main() async throws {
        precondition(!matches("Notion",in:"Notion2") && matches("Notion",in:"次はNotionに"))
        precondition(edits(clean("四半期"),clean("市販機")) == 3)
        if CommandLine.arguments.contains("--metrics-only") { return }
        let reference = clean("開発チームと営業チームで進捗を確認してから、予算の見直しについて相談しましょう。四半期ごとの売上高と営業利益を集計して、経営企画部に提出してください。")
        let root = URL.currentDirectory().appending(path:"build/whisper")
        func read(_ name:String) throws -> [Float] {
            let file = try AVAudioFile(forReading:root.appending(path:name + ".aiff"))
            let audio = try AudioTimeline.read(file,0,10)
            guard audio.contains(where:{ abs($0)>0.007 }) else { throw Issue("Missing speech in " + name) }
            return audio
        }
        func trimmed(_ name:String) throws -> [Float] {
            let x = try read(name)
            return Array(x[x.firstIndex { abs($0)>0.007 }!...x.lastIndex { abs($0)>0.007 }!])
        }
        let first = try trimmed("fourth"), second = try trimmed("fast")
        let products = [["Notion","Figma"],["GitHub","Slack"],["JavaScript","TypeScript"],["PDF","CSV"],["Google Drive","Google Meet"],["Docker","Python"]]
        let references = [
            "Notionに議事録を残して、Figmaでデザインを確認します。",
            "GitHubでコードを確認し、Slackに結果を送ります。",
            "JavaScriptからTypeScriptに移行します。",
            "PDFとCSVを添付してください。",
            "Google Driveに保存して、Google Meetで共有します。",
            "DockerとPythonのバージョンを確認します。"
        ].map(clean)
        precondition(references.count == products.count)
        let glossary = Glossary(englishTerms:true)
        for engine in [SpeechEngine.whisper,.turbo] {
            let model = root.appending(path:engine == .turbo ? TurboModel.name : WhisperDecoder.modelName)
            if engine == .turbo && !TurboModel.available(at:model) { continue }
            let decoder = try await WhisperDecoder.load("ja-JP",engine:engine,model:model)
            var hits = 0, sentenceErrors = 0, characters = 0
            let cases = CommandLine.arguments.contains("--cached") ? Array(products.prefix(1)) : products
            for (i,terms) in cases.enumerated() {
                let raw = try await decoder.recognize(read(i == 0 ? "mixed" : "product\(i)")).map(\.text).joined()
                let text = glossary.apply(raw)
                let missed = terms.filter { !matches($0,in:text) }
                hits += terms.count - missed.count
                let distance = edits(references[i],clean(text))
                sentenceErrors += distance
                characters += references[i].count
                print("CHECK",engine.rawValue,i,raw,text,"missed",missed,"edits",distance)
            }
            print("TOTAL",engine.rawValue,"products",hits,"/",cases.count*2)
            print("TOTAL",engine.rawValue,"sentence edits",sentenceErrors,"/",characters)
            let tone = (0..<32000).map { Float(0.035 * sin(Double($0) * 2 * Double.pi * 440 / 16000)) }
            let zeros = [Float](repeating:0,count:4800)
            for signal in [zeros + tone, tone + zeros, zeros + tone + zeros] {
                let result = try await decoder.recognize(signal)
                print("CHECK padded tone",WhisperDecoder.hasActivity(signal),result.map(\.text))
            }
            var errors = 0
            for end in [7.58,7.67,7.76] {
                let start = Int(end * 16000) - first.count - 3200
                var samples = [Float](repeating:0,count:start) + first + [Float](repeating:0,count:3200) + second
                for i in samples.indices { samples[i] += Float(0.008 * sin(Double(i) * 2 * Double.pi * 60 / 16000)) }
                var window = WhisperWindow(file:false)
                let blocks = window.append(samples,finish:true)
                precondition(blocks.flatMap { $0.1 } == samples)
                var text = ""
                for (_,pcm) in blocks { text += try await decoder.recognize(pcm).map(\.text).joined() }
                errors += edits(reference,clean(text))
                print("CHECK boundary",end,blocks.map { $0.0 },text)
            }
            print("TOTAL",engine.rawValue,"boundary edits",errors,"/",reference.count*3)
        }
    }
}
