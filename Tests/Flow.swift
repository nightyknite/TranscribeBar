import Foundation

@main struct Flow {
    @MainActor static func main() async throws {
        let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "/test.json")
        let s = Store(path: path)
        s.target = "en-US"
        await s.start("試験会議",file:URL(fileURLWithPath:CommandLine.arguments[1]))
        for _ in 0..<600 {
            if !s.busy && !s.summarizing && s.translating == 0 { break }
            try await Task.sleep(for:.milliseconds(100))
        }
        guard s.error.isEmpty, !s.busy, !s.summarizing else { throw Issue("Flow failed " + s.error) }
        await s.flush()
        let restored = Store(path: path)
        let meeting = restored.current
        print(meeting.markdown)
        precondition(meeting.title == "試験会議" && meeting.lines.count == 2)
        precondition(meeting.lines.allSatisfy { !$0.translation.isEmpty })
        if s.aiAvailable {
            precondition(meeting.summary.contains("【決定事項】") && meeting.summaryMode == .meeting)
            s.chooseSummary(.seminar)
            for _ in 0..<600 where s.summarizing { try await Task.sleep(for:.milliseconds(100)) }
            await s.flush()
            let alternate = Store(path:path).current
            print(alternate.summary)
            guard alternate.summaryMode == .seminar && SummaryTemplate.seminar.headings.contains(where:{ alternate.summary.contains("【" + $0 + "】") }) else { throw Issue(s.error) }
        }
        precondition(meeting.open.count == 1 && meeting.carryForward([]).isEmpty)
        let copy = meeting.carryForward([meeting.open[0].id])
        precondition(copy.count == 1 && copy[0].id != meeting.open[0].id)
        let second = Meeting(title:"次の会議",lines:copy)
        restored.addMeeting(second)
        await restored.flush()
        let third = second.carryForward([copy[0].id])
        let again = Store(path:path)
        precondition(again.context(third[0]).contains("火曜日"))
        precondition(again.context(third[0]).contains("月曜日"))
        print("Import, translation, summary, persistence and handoff OK")
    }
}
