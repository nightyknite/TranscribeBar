import Foundation
import FoundationModels

@main struct ChatCheck {
    @MainActor static func main() async throws {
        let proposal = try ChatScope.meeting.context("先行公開はいつですか？", in:.example)
        precondition(proposal.prompt.contains("提案を含む"))
        let number = proposal.proposals.keys.first!
        precondition(proposal.annotated("来週です。[\(number)]").contains("前後の発言"))
        let fallback = proposal.annotated("来週の火曜に決定されています。")
        precondition(fallback.contains("決定しましょう") && !fallback.contains("決定されています"))
        let other = proposal.sources.indices.map { $0 + 1 }.first { proposal.proposals[$0] == nil }!
        precondition(proposal.annotated("回答[\(other)]") == "回答[\(other)]")
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appending(path: "meetings.json")
        let store = Store(path: path)
        let meeting = Meeting(title: "終了確認", lines: (1...43).map {
            Line(source: "PC音声", seconds: Double($0), text: "発言\($0)")
        }, summary: "直前の要約")
        store.addMeeting(meeting, open: true)
        store.select(meeting.id)
        await store.flush()
        typealias Failure = LanguageModelSession.GenerationError
        let context = Failure.Context(debugDescription: "Detected content likely to be unsafe")
        let blocked = Failure.guardrailViolation(context)
        precondition(AIProblem.describe(Failure.refusal(.init(transcriptEntries: []),context)).pauseAutomaticSummary)
        precondition(!AIProblem.describe(Failure.rateLimited(context)).pauseAutomaticSummary)
        precondition(AIProblem.describe(Failure.exceededContextWindowSize(context)).message.contains("文字量"))
        var calls = 0
        store.ai.available = { true }
        store.ai.answer = { mode, prompt in
            calls += 1
            precondition(mode == .meeting && !prompt.contains("直前の要約") && prompt.contains("発言43"))
            throw blocked
        }
        func waitForAI() async throws {
            for _ in 0..<500 where store.aiBusy || store.summarizing {
                try await Task.sleep(for: .milliseconds(5))
            }
            precondition(!store.aiBusy && !store.summarizing)
            await store.flush()
        }
        store.phase = "収録中"
        precondition(!store.ask("  ") && !store.ask(String(repeating: "あ", count: 301)))
        precondition(store.ask(" n ") && !store.ask("再送"))
        try await waitForAI()
        precondition(store.live && store.error.isEmpty && store.chatFailure?.question == "n")
        precondition(store.chatFailure?.reason.contains("安全判定") == true && calls == 1)
        precondition(store.current.chat == ["あなた　n"])
        var attempts = 0
        store.ai.summarize = { _,_,_ in
            attempts += 1
            throw blocked
        }
        await store.stop()
        try await waitForAI()
        precondition(!store.busy && store.error.isEmpty && store.saveFailure.isEmpty)
        precondition(store.summaryProblem?.pauseAutomaticSummary == true && attempts == 1)
        precondition(store.current.summary == meeting.summary)
        store.summarize()
        try await waitForAI()
        precondition(attempts == 1)
        let saved = Store(path: path)
        precondition(saved.recovered.isEmpty && saved.current.lines.count == 43 && saved.current.chat == ["あなた　n"])
        print("Blocked chat and stop-time summary: no modal, 43 lines finalized, previous summary preserved")
        let demo = store.meetings.last!.id
        store.select(demo)
        precondition(store.chatFailure == nil && store.summaryProblem == nil)
        store.select(meeting.id)
        precondition(store.chatFailure != nil && store.summaryProblem != nil)
        store.ai.answer = { mode, prompt in
            calls += 1
            switch mode {
            case .question: precondition(prompt == "質問\n日程は？")
            case .summary: precondition(prompt.contains("直前の要約") && !prompt.contains("発言43"))
            case .meeting, .recent: preconditionFailure()
            }
            return "回答"
        }
        precondition(store.ask("日程は？", scope: .question))
        try await waitForAI()
        precondition(store.chatFailure == nil && store.current.chat.last == "回答")
        precondition(store.ask("日程は？", scope: .summary))
        try await waitForAI()
        precondition(calls == 3)
        store.ai.summarize = { _,_,_ in LocalSummary.Result(text:"更新後の要約") }
        store.summarize(refresh: true)
        try await waitForAI()
        precondition(store.summaryProblem == nil && Store(path: path).current.summary == "更新後の要約")
        print("Manual retry, meeting isolation, question-only and summary-only inputs OK")
        let short = Meeting(title:"挨拶",lines:[Line(source:"マイク",seconds:0,text:"こんにちは。")])
        store.addMeeting(short)
        store.select(short.id)
        store.ai.summarize = { _,_,_ in LocalSummary.Result(quotes:[]) }
        store.summarize()
        try await waitForAI()
        precondition(store.summaryProblem == nil && store.current.summaryQuotes?.isEmpty == true)
        precondition(Store(path:path).current.summaryQuotes?.isEmpty == true)
        store.select(meeting.id)
        store.summarize(refresh:true)
        try await waitForAI()
        precondition(store.current.summary == "更新後の要約" && store.summaryProblem != nil)
        print("Empty highlights persisted, previous summary protected OK")
        store.ai.answer = { _,_ in throw blocked }
        store.error = "音声の警告"
        precondition(store.ask("質問"))
        store.select(demo)
        try await waitForAI()
        precondition(store.chatFailure == nil && store.error == "音声の警告")
        store.select(meeting.id)
        precondition(store.chatFailure?.question == "質問")
        store.error = ""
        store.ai.summarize = { _,_,_ in preconditionFailure("Unexpected generation on quit") }
        store.insertLines([Line(source: "PC音声", seconds: 44, text: "最後")], at: 43)
        store.phase = "一時停止中"
        store.quitting = true
        await store.stop()
        try await waitForAI()
        precondition(store.error.isEmpty && Store(path: path).meetings.first(where: { $0.id == meeting.id })?.lines.count == 44)
        print("Audio alert retained, quit saves final line without starting generation")
        if CommandLine.arguments.contains("--model") {
            let ai = MeetingAI()
            guard ai.available() else { throw Issue("Apple Intelligence unavailable") }
            let prompt = try ChatScope.meeting.context("先行公開はいつですか？", in: .example).prompt
            let answer = try await ai.answer(.meeting, prompt)
            precondition(!answer.isEmpty)
            print("Sample meeting:", proposal.annotated(answer))
            let reply = try await ai.answer(.question, ChatScope.question.context("日本の首都は？", in: .example).prompt)
            precondition(!reply.isEmpty)
            print("Question only:", reply)
            let summary = try await ai.summarize(.meeting, LocalSummary.Result(), Meeting.example.lines)
            precondition(!summary.text.isEmpty && !summary.text.contains("任せます"))
            let decisions = summary.quotes?.filter { $0.section == 1 }
            precondition(decisions?.map(\.text) == ["初日の対象は既存ユーザーに決定しました。"])
            precondition(summary.quotes?.allSatisfy { quote in Meeting.example.lines.contains { $0.text == quote.text } } == true)
            print("Sample summary:", summary.text)
            let old = Line(source:"マイク",seconds:1,text:"公開日は火曜に決定しました。")
            let update = Line(source:"PC音声",seconds:72,text:"公開日を金曜に変更しました。")
            let initial = try await ai.summarize(.meeting,.init(),[old])
            let conditional = Line(source:"PC音声",seconds:60,text:"公開日は承認が下りれば木曜に変更します。")
            let pending = try await ai.summarize(.meeting,initial,[conditional])
            precondition(pending.quotes?.filter { $0.section == 1 }.map(\.id) == [old.id])
            let revised = try await ai.summarize(.meeting,pending,[update])
            precondition(revised.quotes?.map(\.id) == [update.id] && revised.quotes?.first?.section == 1 && !revised.text.contains("火曜"))
            print("Incremental correction:",revised.text)
        }
    }
}
