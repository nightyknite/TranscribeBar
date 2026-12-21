import Foundation

@main struct LanguageCheck {
    @MainActor static func main() async throws {
        let en = CommandLine.arguments.contains("--english")
        precondition(AppLanguage.english == en)
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let path = dir.appending(path:"meetings.json")
        let suite = "Preferences." + UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName:suite) }
        let store = Store(path:path,defaults:UserDefaults(suiteName:suite)!)
        precondition(store.language == (en ? "en-US" : "ja-JP"))
        store.language = en ? "ja-JP" : "en-US"
        precondition(ui("文字起こし") == (en ? "Transcript" : "文字起こし"))
        precondition(ui(AudioAccess.system.rawValue) == (en ? "System audio" : "PC音声"))
        store.phase = "収録中"
        precondition(store.live && ui(store.phase) == (en ? "Recording" : "収録中"))
        store.phase = ""
        var m = Meeting(title:"Test", lines:[
            Line(source:"マイク",seconds:0,text:"We agreed to launch Friday.",kind:.decision,voiceID:"話者A"),
            Line(source:"PC音声",seconds:3,text:"Call (212) 555-0100 or jo@example.org.",speaker:"Jo"),
            Line(source:"録音",seconds:7,text:"See you then."),
            Line(source:"メモ",seconds:9,text:"Private note")])
        m.summaryTemplate = "商談"
        store.addMeeting(m)
        await store.flush()
        let saved = Store(path:path).current
        precondition(saved.speech.count == 3 && saved.lines.first?.source == "マイク")
        precondition(saved.summaryMode == .sales && saved.summaryTemplate == "商談")
        precondition(saved.lines[0].voiceID == "話者A" && saved.lines[1].speakerName == "Jo")
        for format in [Output.text,.subtitles,.data,.notes] {
            let out = try saved.output(format)
            precondition(out.contains(en ? "System audio" : "PC音声"))
            precondition(out.contains(en ? "Speaker A" : "話者A"))
            precondition(out.contains("We agreed to launch Friday."))
            precondition(out.contains("Private note") == (format == .notes))
        }
        for mode in SummaryTemplate.allCases {
            let doc = try saved.aiExport(AIOptions(template:mode,custom:"Extract dates"))
            precondition(doc.content.contains(en ? "Write in English" : "日本語で"))
            precondition(!doc.content.contains("555-0100") && !doc.content.contains("example.org"))
            precondition(!doc.content.contains("Private note") && doc.content.contains(ui(mode.rawValue)))
        }
        let context = try ChatScope.meeting.context("When is the launch?",in:saved)
        precondition(context.prompt.contains(en ? "Question" : "質問"))
        precondition(context.sources.contains(saved.lines[0].id))
        precondition(SummaryTemplate.meeting.headings.first == (en ? "Highlights" : "要点"))
        print(en ? "English" : "Japanese", "UI, input state, stored IDs, all exports, masking and chat context OK")
        let mixed = Meeting(title:"Mixed", lines:[Line(source:"マイク",seconds:0,text:"Launch は金曜です。")] +
            (1...10).map { Line(source:"マイク",seconds:Double($0),text:"When was the meeting?") })
        let hits = try LibraryAnswer.meetingSources(mixed,question:"When was the launch?")
        precondition(hits.contains { $0.hit.line?.id == mixed.lines[0].id })
        #if WHISPER
        if let i = CommandLine.arguments.firstIndex(of:"--audio") {
            let url = URL(fileURLWithPath:CommandLine.arguments[i+1])
            var spoken = ""
            try await transcribeFile(url, language:"en-US", recognizer:.whisper) { _,text,final,_,_,_ in
                if final { spoken += text }
            }
            print("English Whisper:",spoken)
            precondition(spoken.lowercased().contains("friday"))
        }
        #endif
        if en && CommandLine.arguments.contains("--model") {
            let ai = MeetingAI()
            guard ai.available() else { throw Issue("Apple Intelligence unavailable") }
            let answer = try await ai.answer(.meeting,context.prompt)
            let notes = try await ai.summarize(.meeting, .init(),saved.lines)
            precondition(notes.text.contains("Decisions") && notes.text.contains("We agreed to launch Friday."))
            print(answer,notes.text)
        }
    }
}
