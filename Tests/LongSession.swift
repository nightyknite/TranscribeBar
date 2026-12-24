import Foundation

private final class SimulatedInput: CaptureSession {
    var receive: Receive?
    func start(mode:Int, language:String, voices:VoiceGroups?, receive:Receive?, meter:@escaping Meter,
               status:@escaping CaptureMessage) async throws { self.receive = receive }
    func stop(discard:Bool) async {}
}

@main struct LongSession {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        let path = root.appending(path:"meetings.json")
        let key = UUID().uuidString
        let defaults = UserDefaults(suiteName:key)!
        defer {
            try? FileManager.default.removeItem(at:root)
            defaults.removePersistentDomain(forName:key)
        }
        let store = Store(path:path,defaults:defaults)
        store.options = RecognitionOptions(defaults)
        store.mode = 1
        store.automaticTitles = false
        let input = SimulatedInput()
        store.makeCapture = { _ in input }
        if CommandLine.arguments.contains("--model") {
            guard store.aiAvailable else { throw Issue("Apple Intelligence unavailable") }
            await store.start("要約の引き継ぎ")
            guard store.live, let receive = input.receive else { throw Issue("Missing input") }
            let sample = ["予算は十万円に決定しました。","広報の打ち合わせです。","前回の資料を読みます。",
                          "資料は二枚です。","質問はありますか？","ありません。",
                          "次は公開日です。","会場は前回と同じです。","公開日は火曜に決定しました。",
                          "よろしくお願いします。","次は準備です。","日程を確認します。",
                          "公開日を金曜に変更しました。","カレンダーを開きます。","共有します。",
                          "ありがとうございます。","資料を確認します。","以上です。"]
            for (i,text) in sample.enumerated() {
                let t = Double(i == 12 ? 32 : i*3)
                receive(i == 12 ? "PC音声" : "マイク",text,true,t,t+1,nil)
                if i%6 == 5 {
                    for _ in 0..<600 where store.summarizing { try await Task.sleep(for:.milliseconds(100)) }
                    guard !store.summarizing && store.summaryProblem == nil else { throw Issue("Summary failed") }
                }
            }
            await store.stop()
            await store.flush()
            let saved = Store(path:path,defaults:defaults).current
            let decisions = saved.summaryQuotes?.filter { $0.section == 1 }.map(\.text)
            precondition(decisions == [sample[0],sample[12]])
            precondition(!saved.summary.contains("質問はありますか") && !saved.summary.contains("ありがとうございます"))
            precondition(saved.lines.count == 18 && saved.lines[11].seconds == 32)
            print("Apple Intelligence retained budget and updated release date",saved.summary)
            return
        }
        store.ai.available = { true }
        var work = 0, largest = 0, requests = 0
        // Rebuild the ordered source IDs from each prefix. A stale prefix,
        // a duplicate, or a skipped line fails even when the line count agrees.
        var sourceIDs = [UUID]()
        store.ai.summarize = { _,previous,lines in
            let prefix = Int(previous.text) ?? 0
            precondition(prefix <= sourceIDs.count)
            sourceIDs.removeLast(sourceIDs.count-prefix)
            sourceIDs.append(contentsOf:lines.map(\.id))
            work += lines.count
            requests += 1
            largest = max(largest,lines.count)
            return .init(text:String(sourceIDs.count))
        }
        func settle() async throws {
            for _ in 0..<1000 where store.summarizing { await Task.yield() }
            guard !store.summarizing && store.summaryProblem == nil else { throw Issue("Summary stalled") }
            precondition(store.current.lines.map(\.id) == sourceIDs)
        }
        let ordered = CommandLine.arguments.contains("--ordered")
        let frequent = CommandLine.arguments.contains("--frequent")
        let interval = frequent ? 6 : 12
        await store.start("Two hours")
        guard store.live, let receive = input.receive else { throw Issue("Mock recording did not start") }
        for i in 0..<2400 {
            // Swap the two utterances straddling a summary boundary.
            var n = i
            if !ordered {
                if i%interval == 5 && i+1 < 2400 { n += 1 }
                if i >= 6 && (i-6)%interval == 0 { n -= 1 }
            }
            let t = Double(n*3)
            receive(n.isMultiple(of:2) ? "マイク" : "PC音声","発言 \(n)",true,t,t+2,nil)
            if i%6 == 5 { try await settle() }
            if i%300 == 299 { await store.flush() }
        }
        await store.stop()
        try await settle()
        await store.flush()
        let read = Store(path:path,defaults:defaults).current
        precondition(read.lines.map(\.id) == sourceIDs && read.summary == "2400")
        for (n,line) in read.lines.enumerated() {
            precondition(line.text == "発言 \(n)" && line.seconds == Double(n*3) && line.end == Double(n*3+2))
        }
        print("2 hours",ordered ? "ordered" : frequent ? "frequent" : "delayed","requests",requests,"input lines",work,"largest",largest,"restored",read.lines.count)
        precondition(largest <= 12 && work <= 6000)
        if ordered { precondition(requests == 400 && work == 2400) }

        // A much older insertion must invalidate the cached prefix.
        await store.start("Deep correction")
        guard let next = input.receive else { throw Issue("Missing second input") }
        for i in 0..<18 {
            next("マイク","新しい会議 \(i)",true,Double(i+1),Double(i+2),nil)
            if i%6 == 5 { try await settle() }
        }
        let priorWork = work
        next("PC音声","冒頭の発言",true,0,1,nil)
        store.summarize()
        try await settle()
        precondition(work-priorWork == 19)
        let beforeEdit = work
        store.changeLine(store.current.lines[0].id) { $0.text = "訂正済み" }
        try await settle()
        precondition(work-beforeEdit == 19)
        next("PC音声","終了直前",true,17.5,18,nil)
        await store.stop()
        try await settle()
        await store.flush()
        let final = Store(path:path,defaults:defaults).current
        precondition(final.lines.count == 20 && final.lines[0].text == "訂正済み")
        precondition(final.lines[18].text == "終了直前" && final.summary == "20")
        print("Meeting isolation, deep insertion, edit and stop-time flush OK")
    }
}
