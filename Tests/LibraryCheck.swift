import SwiftUI

@main struct LibraryCheck {
    @MainActor static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let path = folder.appending(path:"meetings.json")
        let s = Store(path:path)
        await s.flush()
        let demo = s.current
        precondition(demo.demo && demo.folder == nil && demo.tags == nil)
        var first = Meeting(title:"製品企画 ・ 初回", date:Date(timeIntervalSince1970:1785801600))
        let old = Line(source:"マイク",seconds:16,text:"新機能の公開予定日は9月10日です。",translation:"September 10",kind:.decision,speaker:"佐藤")
        let action = Line(source:"PC音声",seconds:42,text:"営業チームに公開予定日を連絡します。",kind:.task)
        first.lines = [old,action,Line(source:"メモ",seconds:59,text:"個人メモのみ")]
        first.chat = ["質問の履歴だけ","次の質問の履歴"]
        first.summary = "概要の検索"
        s.addMeeting(first)
        s.organize(first.id,folder:" 開発部 ",tags:" 企画、 API , Ａｐｉ ， 企画")
        var second = Meeting(title:"製品企画 ・ 最終確認",date:first.date.addingTimeInterval(7*86400))
        let latest = Line(source:"マイク",seconds:365,text:"テスト期間を延長し、新機能の公開予定日を9月24日に変更することに決定しました。",kind:.decision,speaker:"高橋")
        second.lines = [latest,Line(source:"PC音声",seconds:387,text:"本日中に公開予定日の変更をお知らせページに反映します。",kind:.task),Line(source:"メモ",seconds:411,text:"確認済み",kind:.task,done:true)] + first.carryForward([action.id])
        s.addMeeting(second)
        s.organize(second.id,folder:"開発部",tags:"企画、リリース")
        let outside = Meeting(title:"別プロジェクト",lines:[Line(source:"録音",seconds:0,text:"新機能の公開予定日は12月1日です。")])
        s.addMeeting(outside)
        await s.flush()
        let restored = Store(path:path)
        precondition(restored.folders == ["開発部"] && restored.allTags.count == 3)
        let rows = restored.meetings
        let scoped = LibraryFilter(query:"公開予定日",folder:"開発部",tag:"企画")
        let hits = try scoped.results(rows)
        precondition(hits.count == 2 && hits[0].hits.first?.line?.id == latest.id)
        let chats = try LibraryFilter(query:"質問の履歴").results(rows)
        precondition(chats[0].hits.count == 2)
        restored.openResult(first.id,hit:chats[0].hits[1])
        precondition(restored.selected == first.id && restored.chatFocus == 1 && restored.tab == 1)
        restored.openResult(second.id,hit:hits[0].hits[0])
        precondition(restored.selected == second.id && restored.focus == latest.id && restored.tab == 0 && restored.chatFocus == nil)
        for key in ["SEPTEMBER","佐藤　公開予定日","質問の履歴","個人メモ","概要の検索","ａｐｉ"] {
            let result = try LibraryFilter(query:key).results(rows)
            precondition(result.map(\.id) == [first.id],key)
        }
        let unfiled = try LibraryFilter(folder:"").results(rows)
        precondition(unfiled.count == 2)
        let tasks = LibraryFilter(page:.tasks)
        let open = try tasks.results(rows)
        precondition(open.flatMap(\.hits).count == 3)
        let all = try LibraryFilter(page:.tasks,includeDone:true).results(rows)
        precondition(all.flatMap(\.hits).count == 4)
        restored.changeLine(action.id,in:first.id) { $0.done = true }
        await restored.flush()
        let saved = Store(path:path)
        let remaining = try tasks.results(saved.meetings)
        precondition(remaining.count == 1 && remaining[0].id == second.id && remaining[0].hits.count == 2)
        saved.organize(second.id,folder:"",tags:"")
        await saved.flush()
        let cleared = Store(path:path).meetings.first { $0.id == second.id }!
        precondition(cleared.folder == nil && cleared.tags == nil)
        let question = "新機能の公開予定日は何日から何日に変わりましたか？"
        let groups = try LibraryFilter(page:.ask,folder:"開発部").results(rows)
        let sources = try LibraryAnswer.sources(groups,question:question)
        precondition(sources.count == 4 && Set(sources.prefix(2).map { $0.hit.meeting }) == [first.id,second.id])
        precondition(sources.allSatisfy { $0.hit.line?.isSpeech == true })
        precondition(sources.contains { $0.hit.line?.id == old.id } && sources.contains { $0.hit.line?.id == latest.id })
        let unrelated = (0..<10).map { Meeting(title:"在庫管理 \($0)",lines:[Line(source:"マイク",seconds:15,text:"倉庫を点検。")]) }
        let mixed = try LibraryFilter(page:.ask).results(unrelated + [first,second])
        let relevant = try LibraryAnswer.sources(mixed,question:"公開予定日")
        precondition(Set(relevant.map(\.hit.meeting)) == [first.id,second.id] && relevant.count == 4)
        let general = try LibraryAnswer.sources(mixed,question:"全体の概要")
        precondition(general.count == 8 && Set(general.map(\.hit.meeting)).count == 8)
        for type in Output.allCases {
            let organized = rows.first { $0.id == first.id }!
            let exported = try organized.output(type)
            precondition(!exported.contains("開発部") && !exported.contains("API"))
        }
        let big = Meeting(title:"大量データ",lines:(0..<10000).map { Line(source:"録音",seconds:Double($0),text:"発言の検索 \($0)") })
        let found = try LibraryFilter(query:"９９９９").results([big])
        precondition(found.first?.hits.first?.line?.seconds == 9999)
        let excerpts = try LibraryAnswer.sources(LibraryFilter(page:.ask).results([big]),question:"発言の検索 9999")
        precondition(excerpts.count == 8 && excerpts.contains { $0.excerpt.contains("9999") })
        print("Storage, search, tags, task isolation, scoped AI sources and 10,000 lines OK")
        if CommandLine.arguments.contains("--ai") {
            let answer = try await LibraryAnswer.answer(question,sources:sources)
            print(answer)
            precondition(!answer.isEmpty && !answer.contains("12月1日"))
        }
        if CommandLine.arguments.contains("--ui") {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            app.finishLaunching()
            let view = NSHostingView(rootView:LibraryView(store:s,filter:scoped).foregroundStyle(ink).tint(pine).preferredColorScheme(.light))
            view.setFrameSize(view.fittingSize)
            let window = NSWindow(contentRect:view.bounds,styleMask:[.titled],backing:.buffered,defer:false)
            window.contentView = view
            window.center()
            window.orderFront(nil)
            try await Task.sleep(for:.milliseconds(900))
            let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/test/library.png"))
        }
    }
}
