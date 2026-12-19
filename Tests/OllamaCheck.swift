import SwiftUI

@main struct OllamaCheck {
    static func mock(_ status: String, reply: String = #"{"answer":"回答"}"#, redirect: Bool = false) -> Ollama {
        Ollama("local:4b") { request in
            let url = request.url!
            precondition(url.host == "127.0.0.1" && url.port == 11434 && url.scheme == "http")
            let body: String
            switch url.path {
            case "/api/status":
                precondition(request.httpBody == nil)
                body = status
            case "/api/tags":
                precondition(!redirect && status.contains("true") && request.httpBody == nil)
                body = #"{"models":[{"name":"local:4b"},{"name":"big:cloud"},{"name":"alias","remote_model":"x"},{"name":"remote","remote_host":"example.org"}]}"#
            case "/api/chat":
                precondition(!redirect && status.contains("true") && request.httpMethod == "POST")
                let input = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
                precondition(input["model"] as? String == "local:4b" && input["stream"] as? Bool == false)
                body = try String(decoding:JSONSerialization.data(withJSONObject:["done":true,"message":["content":reply]]),as:UTF8.self)
            default: preconditionFailure()
            }
            return (Data(body.utf8), HTTPURLResponse(url:url,statusCode:redirect ? 302 : 200,httpVersion:nil,headerFields:nil)!)
        }
    }

    @MainActor static func main() async throws {
        let enabled = #"{"cloud":{"disabled":true}}"#
        let service = mock(enabled)
        let names = try await service.models()
        precondition(names == ["local:4b"])
        for blocked in [mock(#"{"cloud":{"disabled":false}}"#), mock("{}"), mock(enabled,redirect:true),
                        mock(enabled,reply:"  "), mock(enabled,reply:#"{"answer":"</think>混入"}"#),
                        mock(enabled,reply:#"{"answer":" "}"#), Ollama("alias",transport:service.transport)] {
            do { _ = try await blocked.chat("指示","質問"); preconditionFailure() }
            catch is Ollama.Failure {}
        }
        let meetingAI = MeetingAI(ollama:mock(enabled,reply:#"{"topic":1,"followUp":5}"#))
        let digest = try await meetingAI.summarize(.meeting, .init(), Meeting.example.lines)
        precondition(digest.quotes?.contains { $0.seconds == 3 } == true)
        let brief = MeetingAI(ollama:mock(enabled,reply:#"{"theme":"進捗","chapters":"内容","highlights":"要点"}"#))
        let video = try await brief.summarize(.video,.init(),Meeting.example.lines)
        precondition(video.text.contains("進捗"))
        print("Loopback, cloud rejection, redirects, aliases, invalid responses, typed summaries OK")

        let suite = "TranscribeBarTest." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let root = FileManager.default.temporaryDirectory.appending(path:suite)
        defer { defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:root) }
        let path = root.appending(path:"test.json")
        let store = Store(path:path,defaults:defaults)
        await store.flush()
        precondition(store.ai.ollama == nil)
        store.setAI(model:"local:4b")
        precondition(Store(path:path,defaults:defaults).ai.ollama?.model == "local:4b")
        store.setAI(model:nil)
        precondition(Store(path:path,defaults:defaults).ai.ollama == nil)
        var m = Meeting(title:"試験会議", date:Date(timeIntervalSince1970:1797685260))
        let first = Line(source:"PC音声",seconds:3,text:"青空計画の予算はいくらですか？")
        let second = Line(source:"マイク",seconds:7,text:"金額は八十万円に決定しました。")
        m.lines = [first,second,Line(source:"メモ",seconds:10,text:"青空計画は非公開メモ"),
                   Line(source:"引継ぎ・別の会議",seconds:11,text:"青空計画は別の資料")]
        m.lines += (0..<1000).map { Line(source:"PC音声",seconds:Double(20+$0),text:"在庫を点検します。番号は\($0)です。") }
        m.summary = "古い要約"
        m.chat = ["古いチャット"]
        let question = "青空計画の予算はいくらですか？"
        let context = try ChatScope.meeting.context(question,in:m)
        precondition(context.sources.count <= 6 && context.sources.contains(first.id) && context.sources.contains(second.id))
        precondition(!context.prompt.contains("非公開") && !context.prompt.contains("別の資料") && !context.prompt.contains("古い"))
        let summary = try ChatScope.summary.context(question,in:m)
        let recent = try ChatScope.recent.context(question,in:m)
        precondition(summary.sources.isEmpty && !summary.prompt.contains("八十万") && recent.prompt.contains("古い要約"))
        store.addMeeting(m)
        store.select(m.id)
        store.ai = MeetingAI(ollama:mock(enabled,reply:#"{"answer":"予算は八十万円です。[2]"}"#))
        precondition(store.ask(question))
        for _ in 0..<500 where store.aiBusy { try await Task.sleep(for:.milliseconds(10)) }
        await store.flush()
        precondition(!store.aiBusy && store.chatFailure == nil && store.saveFailure.isEmpty)
        let saved = Store(path:path,defaults:defaults).current
        precondition(saved.id == m.id && saved.lines.count == m.lines.count)
        precondition(saved.chatSources?[2] == context.sources && saved.chat.last == "予算は八十万円です。[2]")
        let groups = try LibraryFilter(page:.ask).results([m])
        let records = try LibraryAnswer.sources(groups,question:question)
        precondition(records.map { $0.hit.line?.id } == [first.id,second.id])
        let filtered = try LibraryFilter(page:.ask,query:"青空計画").results([m])
        let limited = try LibraryAnswer.sources(filtered,question:question)
        precondition(limited.map { $0.hit.line?.id } == [first.id])
        let separate = Meeting(title:"別案件",date:m.date.addingTimeInterval(86400),
                               lines:[Line(source:"マイク",seconds:5,text:"夕焼け計画の予算は三万円です。")])
        let mixed = try LibraryAnswer.sources(LibraryFilter(page:.ask).results([m,separate]),question:question)
        precondition(Set(mixed.map { $0.hit.meeting }) == [m.id,separate.id])
        print("Engine preferences, full meeting, adjacent turns, scope and source persistence OK")
        if CommandLine.arguments.contains("--managed") {
            let location = root.appending(path:"managed")
            let runtime = OllamaRuntime(directory:location,installedExecutables:[])
            defer { runtime.stop() }
            let archive = URL(filePath:"build/ollama/ollama-darwin.tgz").absoluteURL
            let invalid = root.appending(path:"invalid.tgz")
            try Data("invalid".utf8).write(to:invalid)
            do { try await runtime.install(archive:invalid); preconditionFailure("Accepted invalid archive") }
            catch is Ollama.Failure {}
            precondition(runtime.needsInstall)
            try await runtime.install(archive:archive)
            precondition(!runtime.needsInstall)
            print("Archive installed. Starting Ollama.")
            let initial = try await runtime.models()
            precondition(initial.isEmpty)
            print("Ollama ready. Registering the test model.")
            try await Ollama.pullRecommended { _ in }
            let downloaded = try await runtime.models()
            precondition(downloaded == [Ollama.recommended])
            print("Model registered. Generating a reply.")
            let answer = try await MeetingAI(ollama:Ollama(Ollama.recommended)).answer(.question,"日本の首都は？")
            precondition(answer.contains("東京"))
            print("Verified Ollama archive, started local-only server, added model and generated a reply")
        }
        if CommandLine.arguments.contains("--ui") {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            app.finishLaunching()
            store.setAI(model:"qwen3:4b")
            let view = NSHostingView(rootView:AISettings(store:store).foregroundStyle(ink).tint(pine).preferredColorScheme(.light))
            view.setFrameSize(view.fittingSize)
            let window = NSWindow(contentRect:view.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
            window.contentView = view
            window.setFrameOrigin(NSPoint(x:-20000,y:-20000))
            window.orderBack(nil)
            try await Task.sleep(for:.milliseconds(800))
            window.setContentSize(view.fittingSize)
            view.layoutSubtreeIfNeeded()
            precondition(view.bounds.width == 500 && view.bounds.height <= 620)
            let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/ai-settings.png"))
            print("Settings size:",view.bounds.size)
            window.orderOut(nil)
        }
        if CommandLine.arguments.contains("--model") {
            let client = Ollama("qwen3:4b")
            let ai = MeetingAI(ollama:client)
            let answer = try await ai.answer(.meeting, context.prompt)
            print("Qwen answer:", answer)
            let result = try await ai.summarize(.meeting,.init(),Meeting.example.lines)
            print("Qwen minutes:", result.text)
            precondition((answer.contains("八十万") || answer.contains("80万")) && result.quotes?.isEmpty == false)
            let other = try await ai.summarize(.video,.init(),Meeting.example.lines)
            precondition(!other.text.isEmpty)
            print("Qwen video summary:",other.text)
            let cross = try await LibraryAnswer.answer(question,sources:mixed,ollama:client)
            print("Qwen library:", cross)
            precondition((cross.contains("八十万") || cross.contains("80万")) && !cross.contains("三万円") && !cross.contains("3万円"))
        }
    }
}
