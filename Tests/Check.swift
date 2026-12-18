import Speech
import AVFoundation
import FoundationModels

@main struct RunChecks {
    static func main() async throws {
        var m = Meeting.example
        precondition(m.open.count == 1)
        precondition(m.lines.filter { $0.kind == .decision }.count == 1)
        precondition(m.lines.filter { $0.kind == .question }.count == 1)
        precondition(m.markdown.contains("- [ ]"))
        m.lines[3].done = true
        m.lines[3].translation = "An example"
        let copy = try JSONDecoder().decode(Meeting.self,from: JSONEncoder().encode(m))
        precondition(copy.open.isEmpty && copy.markdown.contains("- [x]") && copy.markdown.contains("An example"))
        precondition(stamp(3672) == "61:12")
        let rows = Kind.sentences("次回の会議は火曜日に決定しました。月曜日までに資料を作成します。")
        precondition(rows.compactMap(Kind.detect) == [.decision, .task])
        print("Notes OK")
        let locales = await SpeechTranscriber.installedLocales
        print("Speech",locales.map(\.identifier), "AI",SystemLanguageModel.default.availability)
        guard CommandLine.arguments.count == 3 else { return }
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: CommandLine.arguments[1]))
        let module = SpeechTranscriber(locale: Locale(identifier: CommandLine.arguments[2]), preset: .progressiveTranscription)
        let fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])!
        let ch = Channel("test",module,fmt)
        var result = ""
        try await ch.start({ _,text,final,_,_,_ in if final { result += text } }, { print($0) })
        while file.framePosition < file.length {
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,frameCapacity: 1024)!
            try file.read(into: buffer)
            try ch.feed(buffer)
        }
        try await ch.finish()
        print(result)
        precondition(!result.isEmpty)
    }
}
