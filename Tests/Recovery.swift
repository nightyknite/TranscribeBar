import Foundation
import SQLite3

private final class FakeInput: CaptureSession {
    var result: Receive?
    func start(mode: Int, language: String, voices: VoiceGroups?, receive: Receive?, meter: @escaping Meter, status: @escaping CaptureMessage) async throws {
        result = receive
    }
    func stop(discard: Bool) async {}
}

@main struct Recovery {
    @MainActor static func main() async throws {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--child" {
            let store = Store(path:URL(fileURLWithPath:CommandLine.arguments[2]))
            let input = FakeInput()
            store.makeCapture = { _ in input }
            await store.start("中断テスト")
            precondition(store.live)
            input.result?("PC音声","二番目。",true,5,7,nil)
            input.result?("マイク","一番目。",true,2,4,nil)
            input.result?("PC音声","未確定",false,8,9,nil)
            while store.saving { await Task.yield() }
            precondition(store.saveFailure.isEmpty)
            // Kill only this isolated test process, without stop(), quit callbacks, or DB close.
            kill(getpid(), SIGKILL)
            fatalError("Unexpected return")
        }
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let path = root.appending(path:"meetings.json")
        var old = Meeting.example
        old.chat = ["質問","回答"]
        old.lines[3].translation = "Test"
        old.lines[3].done = true
        let original = try JSONEncoder().encode([old,Meeting(title:"別の会議")])
        try original.write(to:path)
        let child = Process()
        child.executableURL = URL(fileURLWithPath:CommandLine.arguments[0])
        child.arguments = ["--child",path.path]
        try child.run()
        child.waitUntilExit()
        precondition(child.terminationReason == .uncaughtSignal && child.terminationStatus == SIGKILL)
        let s = Store(path:path)
        precondition(!s.busy && s.storageAvailable && s.meetings.count == 3)
        precondition(s.recovered == [s.selected] && s.current.title == "中断テスト")
        precondition(s.current.lines.map(\.text) == ["一番目。","二番目。"])
        precondition(s.meetings[1].id == old.id && s.meetings[1].chat == old.chat && s.meetings[1].markdown == old.markdown)
        let untouched = try Data(contentsOf:path)
        precondition(untouched == original)
        let id = s.selected
        s.acknowledge(id)
        s.rename("復元済み")
        s.changeLine(s.current.lines[0].id) { $0.done = true; $0.kind = .task }
        await s.flush()
        let next = Store(path:path)
        precondition(next.recovered.isEmpty && next.current.title == "復元済み" && next.current.lines[0].done)
        next.remove()
        await next.flush()
        let clean = Store(path:path)
        precondition(clean.meetings.count == 2 && clean.selected == old.id)
        print("Legacy import, SIGKILL recovery, chronological order, edits, deletion and acknowledgement OK")

        let corrupt = root.appending(path:"broken.json")
        try Data("broken".utf8).write(to:corrupt)
        let blocked = Store(path:corrupt)
        precondition(!blocked.storageAvailable && !blocked.saveFailure.isEmpty)
        let badData = try Data(contentsOf:corrupt)
        precondition(badData == Data("broken".utf8))
        try original.write(to:corrupt)
        let fixed = Store(path:corrupt)
        precondition(fixed.current.id == old.id)
        print("Failed import rollback and retry OK")

        var lock: OpaquePointer?
        let db = root.appending(path:"meetings.sqlite3")
        precondition(sqlite3_open(db.path,&lock) == SQLITE_OK)
        precondition(sqlite3_exec(lock,"BEGIN IMMEDIATE",nil,nil,nil) == SQLITE_OK)
        clean.rename("自動再試行")
        // Outlast SQLite's first busy timeout, release during the retry.
        try await Task.sleep(for:.milliseconds(2350))
        clean.rename("後続の変更")
        precondition(sqlite3_exec(lock,"ROLLBACK",nil,nil,nil) == SQLITE_OK)
        await clean.flush()
        precondition(clean.saveFailure.isEmpty && !clean.hasUnsavedChanges)
        precondition(Store(path:path).current.title == "後続の変更")
        print("Transient busy retry preserved write order")
        precondition(sqlite3_exec(lock,"BEGIN IMMEDIATE",nil,nil,nil) == SQLITE_OK)
        clean.rename("再試行")
        await clean.flush()
        precondition(!clean.saveFailure.isEmpty && clean.hasUnsavedChanges)
        clean.insertLines([Line(source:"メモ",seconds:90,text:"未保存")],at:clean.current.lines.count)
        sqlite3_exec(lock,"ROLLBACK",nil,nil,nil)
        sqlite3_close(lock)
        clean.retrySave()
        await clean.flush()
        let retry = Store(path:path)
        precondition(retry.current.title == "再試行" && retry.current.lines.last?.text == "未保存")
        print("Locked writer and ordered retry OK")

        let start = Date()
        let long = Meeting(title:"長時間テスト")
        retry.addMeeting(long)
        retry.select(long.id)
        let count = 10_000
        for n in 0..<count {
            let item = Line(source:n%2 == 0 ? "マイク" : "PC音声",seconds:Double(n*3),text:"発言 \(n)")
            retry.insertLines([item],at:n)
            if (n + 1) % 1200 == 0 {
                // Simulate a save boundary at each hour without using real audio.
                await retry.flush()
                precondition(retry.saveFailure.isEmpty)
                let checkpoint = Store(path:path)
                precondition(checkpoint.current.id == long.id && checkpoint.current.lines.count == n + 1)
                precondition(checkpoint.current.lines.last?.seconds == item.seconds)
            } else if n%100 == 0 { await Task.yield() }
        }
        await retry.flush()
        precondition(retry.saveFailure.isEmpty)
        let read = Store(path:path)
        precondition(read.current.lines.count == count && read.current.lines.map(\.id) == retry.current.lines.map(\.id))
        for (n, line) in read.current.lines.enumerated() {
            precondition(line.seconds == Double(n*3) && line.text == "発言 \(n)")
            precondition(line.source == (n%2 == 0 ? "マイク" : "PC音声"))
        }
        let subtitles = try read.current.output(.subtitles)
        precondition(subtitles.components(separatedBy:" --> ").count == count + 1)
        precondition(subtitles.contains("01:00:00,000 --> ") && subtitles.contains("08:19:57,000 --> "))
        print("10,000 lines saved and restored in",Date().timeIntervalSince(start),"seconds")
    }
}
