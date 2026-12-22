import AppKit
import Carbon.HIToolbox
import AVFoundation
import ScreenCaptureKit

final class MockCapture: CaptureSession {
    let fail: Bool
    let delay: Bool
    init(fail: Bool, delay: Bool) { self.fail = fail; self.delay = delay }
    var result: Receive?
    var final = ""
    var stopped: Bool?
    var input = -1
    var startupError:Error?
    func start(mode: Int, language: String, voices: VoiceGroups?, receive: Receive?, meter: @escaping Meter, status: @escaping CaptureMessage) async throws {
        if let startupError { throw startupError }
        if fail { throw Issue("起動失敗") }
        if delay { try await Task.sleep(for: .seconds(10)) }
        input = mode
        result = receive
        await meter("マイク", 0.75)
        await meter("PC音声", 0.5)
    }
    func stop(discard: Bool) async {
        stopped = discard
        if !discard, !final.isEmpty { await result?("マイク", final, true, 1, 3,nil) }
    }
}

@main struct Recording {
    @MainActor static func main() async throws {
        let path = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString + "/meetings.json")
        let s = Store(path:path)
        await s.flush()
        let baseline = s.meetings.count
        var sessions = [MockCapture]()
        var interrupt: CaptureFailure?
        var fail = false, delay = false
        s.makeCapture = { failure in
            interrupt = failure
            let mock = MockCapture(fail:fail, delay:delay)
            sessions.append(mock)
            return mock
        }
        s.mode = 1
        s.settingUp = true
        await s.toggleRecording()
        precondition(sessions.isEmpty)
        s.checkInput()
        for _ in 0..<100 where s.checkMessage != "音量を確認中…" { try await Task.sleep(for:.milliseconds(5)) }
        precondition(s.checking && !s.busy && sessions[0].input == 1 && sessions[0].result == nil)
        precondition(s.levels.count == 2 && s.meetings.count == baseline && !s.hasUnsavedChanges)
        await s.start("blocked")
        precondition(sessions.count == 1)
        await s.endCheck()
        precondition(!s.checking && sessions[0].stopped == true && s.levels.isEmpty)
        s.settingUp = false
        print("Level check and quick-start guard OK")

        await s.toggleRecording()
        let id = s.selected
        precondition(s.live && sessions.count == 2)
        sessions[1].result?("マイク","発言",false,1,2,nil)
        sessions[1].final = "発言その一。"
        precondition(!s.draft.isEmpty && s.current.lines.isEmpty)
        await s.togglePause()
        precondition(s.paused && s.elapsed == 3 && s.current.lines.count == 1 && s.draft.isEmpty && s.levels.isEmpty)
        precondition(sessions[1].stopped == false)
        sessions[1].result?("マイク","遅れた発言",true,4,8,nil)
        s.select(s.meetings.last!.id)
        precondition(s.selected == id && s.current.lines.count == 1)
        fail = true
        await s.togglePause()
        precondition(s.paused && s.error == "起動失敗" && sessions[2].stopped == true)
        s.error = ""
        fail = false
        delay = true
        let resume = Task { await s.togglePause() }
        while !s.preparing { await Task.yield() }
        s.cancelStartup()
        await resume.value
        precondition(s.paused && s.error.isEmpty && s.elapsed == 3)
        delay = false
        await s.togglePause()
        precondition(s.live && s.selected == id)
        sessions[1].result?("マイク","古いセッション",true,1,2,nil)
        sessions.last?.result?("PC音声","発言その二。",true,0.5,2.5,nil)
        await s.togglePause()
        precondition(s.paused && s.elapsed == 5.5)
        await s.toggleRecording()
        precondition(!s.busy && s.selected == id)
        let restored = Store(path:path)
        precondition(restored.current.lines.map(\.seconds) == [1,3.5])
        let subtitle = try restored.current.output(.subtitles)
        precondition(subtitle.contains("00:00:03,500 --> 00:00:05,500"))
        print("Finalization, pause, resume failure, cancellation, offsets and persistence OK")
        let format = AVAudioFormat(standardFormatWithSampleRate:16000, channels:1)!
        let feed = AudioFeed("マイク", format)
        var measured = 0.0
        feed.meter = { _, value in measured = value }
        let pcm = AVAudioPCMBuffer(pcmFormat:format, frameCapacity:3200)!
        pcm.frameLength = 3200
        pcm.floatChannelData![0].update(repeating:0.25, count:3200)
        try feed.feed(pcm)
        for _ in 0..<100 where measured == 0 { try await Task.sleep(for:.milliseconds(5)) }
        precondition(measured > 0.5)
        print("Meter without transcription OK")
        await s.start("音声入力の中断")
        let interrupted = s.selected
        sessions.last?.final = "中断直前。"
        interrupt?(Issue("テスト用の入力切断"))
        for _ in 0..<300 where !s.paused { try await Task.sleep(for:.milliseconds(10)) }
        guard s.paused, s.current.lines.last?.text == "中断直前。", s.error.contains("入力切断") else { throw Issue("Interruption failed: " + s.phase + ", " + s.error + ", " + s.current.transcript) }
        s.error = ""
        await s.togglePause()
        precondition(s.live && s.selected == interrupted)
        await s.stop()
        let afterStop = Store(path:path)
        precondition(afterStop.recovered.isEmpty && afterStop.current.id == interrupted)
        print("Capture interruption, resume and clean shutdown OK")
        let workspace = NotificationCenter()
        let devices = NotificationCenter()
        let engine = AVAudioEngine()
        for sleep in [true,false] {
            await s.start("中断通知テスト")
            let meeting = s.selected
            let sink = interrupt!
            sessions.last?.final = "中断前の発言。"
            var monitor: CaptureInterruptions? = CaptureInterruptions(workspace:workspace,devices:devices,engine:engine) { error in
                Task { @MainActor in sink(error) }
            }
            devices.post(name:.AVAudioEngineConfigurationChange,object:AVAudioEngine())
            await Task.yield()
            precondition(s.live)
            if sleep { workspace.post(name:NSWorkspace.willSleepNotification,object:nil) }
            else { devices.post(name:.AVAudioEngineConfigurationChange,object:engine) }
            for _ in 0..<300 where !s.paused { try await Task.sleep(for:.milliseconds(10)) }
            precondition(monitor != nil && s.paused && s.error.contains(sleep ? "スリープ" : "マイク"))
            monitor = nil
            let checkpoint = Store(path:path)
            precondition(checkpoint.current.id == meeting && checkpoint.current.lines.last?.text == "中断前の発言。")
            s.error = ""
            await s.togglePause()
            precondition(s.live && s.selected == meeting)
            await s.stop()
        }
        print("Simulated sleep and microphone changes, saved tail and manual resume OK")
        let denied = NSError(domain:SCStreamError.errorDomain,code:SCStreamError.Code.userDeclined.rawValue,
                             userInfo:[NSLocalizedDescriptionKey:"TCC denied"])
        precondition(AudioAccess.denied(NSError(domain:"Unrelated",code:denied.code)) == nil)
        precondition(AudioAccess.denied(NSError(domain:denied.domain,code:SCStreamError.Code.failedToStart.rawValue)) == nil)
        await s.start("収録中に許可が失われた場合")
        let recordingID = s.selected
        sessions.last?.final = "最後の発言。"
        interrupt?(denied)
        for _ in 0..<300 where !s.paused { try await Task.sleep(for:.milliseconds(10)) }
        precondition(s.paused && s.errorAccess == .system && s.current.lines.last?.text == "最後の発言。")
        s.error = ""
        await s.togglePause()
        precondition(s.live && s.selected == recordingID && s.errorAccess == nil)
        await s.stop()
        precondition(Store(path:path).current.lines.last?.text == "最後の発言。")
        print("Permission loss pauses capture, preserves last line and resumes the same meeting OK")
        let before = s.meetings.count
        let selected = s.selected
        for (failure,access) in [(denied as Error,AudioAccess.system),(AudioAccess.microphone as Error,.microphone)] {
            s.makeCapture = { _ in
                let mock = MockCapture(fail:false,delay:false)
                mock.startupError = failure
                return mock
            }
            s.checkInput()
            for _ in 0..<100 where s.checking { try await Task.sleep(for:.milliseconds(5)) }
            precondition(s.checkAccess == access && s.checkMessage.contains(access.rawValue))
            await s.endCheck()
            precondition(s.checkAccess == nil)
            await s.start("拒否のテスト")
            await s.flush()
            precondition(!s.busy && s.errorAccess == access && s.error.contains("システム設定") && !s.error.contains("TCC"))
            precondition(s.selected == selected && s.meetings.count == before && Store(path:path).meetings.count == before)
            s.error = ""
            precondition(s.errorAccess == nil)
        }
        print("ScreenCaptureKit and mic denials mapped, level check and history preserved OK")
        try await titles()
        if CommandLine.arguments.contains("--timeout") {
            let before = restored.meetings.count
            restored.makeCapture = { _ in MockCapture(fail:false, delay:false) }
            restored.checkInput()
            for _ in 0..<170 where restored.checking { try await Task.sleep(for:.milliseconds(100)) }
            let after = restored.meetings.count
            precondition(!restored.checking && restored.levels.isEmpty && before == after)
            precondition(restored.checkMessage == "確認が終了しました")
            print("15-second level check timeout OK")
        }
        if CommandLine.arguments.contains("--shortcuts") {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            app.finishLaunching()
            s.shortcuts.setEnabled(true, store: s)
            guard s.shortcuts.enabled else { throw Issue(s.shortcuts.failure) }
            defer { s.shortcuts.setEnabled(false, store: s) }
            // Exercise the actual Carbon handler inside this test process only.
            for (id, state) in [(1,"収録中"),(2,"一時停止中"),(2,"収録中"),(1,"")] {
                for kind in [kEventHotKeyPressed,kEventHotKeyPressed,kEventHotKeyReleased] {
                    var event: EventRef?
                    var key = EventHotKeyID(signature:0x54426172, id:UInt32(id))
                    let result = CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), 0, 0, &event)
                    guard result == noErr, let event else { throw Issue("Event creation failed") }
                    defer { ReleaseEvent(event) }
                    let status = SetEventParameter(event, EventParamName(kEventParamDirectObject),
                        EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &key)
                    guard status == noErr, SendEventToEventTarget(event,GetApplicationEventTarget()) == noErr
                        else { throw Issue("Hotkey delivery failed") }
                    try await Task.sleep(for:.milliseconds(50))
                }
                guard s.phase == state else { throw Issue("Shortcut failed: " + s.phase) }
            }
            print("Hotkey registration, dispatch and repeat suppression OK")
        }
    }
    @MainActor static func titles() async throws {
        let suite = "TranscribeBar.TitleTest." + UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appending(path:suite)
        let defaults = UserDefaults(suiteName:suite)!
        defer {
            defaults.removePersistentDomain(forName:suite)
            try? FileManager.default.removeItem(at:folder)
        }
        let path = folder.appending(path:"meetings.json")
        let store = Store(path:path,defaults:defaults)
        store.ai.available = { true }
        store.ai.summarize = { _,_,_ in .init(text:"要約") }
        let transcript = "秋の先行公開の日程と営業チーム向けの資料配布について確認します。"
        var generationCount = 0
        store.ai.title = { excerpt in
            precondition(excerpt == transcript)
            generationCount += 1
            return "秋の先行公開と営業資料の準備"
        }
        store.makeCapture = { _ in
            let capture = MockCapture(fail:false,delay:false)
            capture.final = transcript
            return capture
        }
        func waitForTitle() async throws {
            for _ in 0..<200 where store.generatingTitle { try await Task.sleep(for:.milliseconds(10)) }
            precondition(!store.generatingTitle)
            await store.flush()
        }
        let note = Line(source:"メモ",seconds:0,text:"タイトルに含めない手入力メモ")
        let speech = Line(source:"マイク",seconds:1,text:transcript)
        precondition(MeetingTitle.prompt([note,speech]) == transcript && MeetingTitle.prompt([note]) == nil)
        precondition(MeetingTitle.clean("不明") == nil && MeetingTitle.clean("会議名\n追加行") == nil)

        await store.start(" ")
        await store.togglePause()
        precondition(generationCount == 0 && !store.generatingTitle)
        await store.stop()
        try await waitForTitle()
        precondition(generationCount == 1 && Store(path:path,defaults:defaults).current.title == "秋の先行公開と営業資料の準備")
        await store.start("手入力の名前")
        await store.stop()
        precondition(!store.generatingTitle && store.current.title == "手入力の名前")

        var reply: CheckedContinuation<String,Never>?
        store.ai.title = { _ in await withCheckedContinuation { reply = $0 } }
        await store.start("")
        await store.stop()
        for _ in 0..<200 where reply == nil { try await Task.sleep(for:.milliseconds(10)) }
        guard let reply else { throw Issue("Expected an in-flight title request") }
        store.rename("編集した名前")
        reply.resume(returning:"遅れて届いた会議名")
        try await waitForTitle()
        precondition(Store(path:path,defaults:defaults).current.title == "編集した名前")

        store.ai.title = { _ in throw Issue("生成失敗") }
        await store.start("")
        let original = store.current.title
        await store.stop()
        try await waitForTitle()
        precondition(store.current.title == original && store.error.isEmpty)
        store.automaticTitles = false
        await store.start("")
        await store.stop()
        precondition(!store.generatingTitle && !Store(path:path,defaults:defaults).automaticTitles)
        print("Automatic titles after finalization, manual edits, failure fallback and opt-out OK")

        if CommandLine.arguments.contains("--title-model") || CommandLine.arguments.contains("--ollama-title-model") {
            let ollama = CommandLine.arguments.contains("--ollama-title-model") ? Ollama(Ollama.recommended) : nil
            let engine = MeetingAI(ollama:ollama)
            guard engine.available() else { throw Issue("AI model unavailable") }
            let value = try await engine.title(MeetingTitle.prompt(Meeting.example.lines)!)
            guard let title = MeetingTitle.clean(value), title.contains("公開") else { throw Issue("Unexpected generated title: " + value) }
            print(engine.name, title)
        }
    }

}
