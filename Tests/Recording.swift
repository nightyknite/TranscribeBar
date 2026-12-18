import AppKit
import Carbon.HIToolbox
import AVFoundation

final class MockCapture: CaptureSession {
    let fail: Bool
    let delay: Bool
    init(fail: Bool, delay: Bool) { self.fail = fail; self.delay = delay }
    var result: Receive?
    var final = ""
    var stopped: Bool?
    var input = -1
    func start(mode: Int, language: String, voices: VoiceGroups?, receive: Receive?, meter: @escaping Meter, status: @escaping CaptureMessage) async throws {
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
        var interrupt: CaptureMessage?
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
        precondition(!s.draft.isEmpty)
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
        interrupt?("テスト用の入力切断")
        for _ in 0..<300 where !s.paused { try await Task.sleep(for:.milliseconds(10)) }
        guard s.paused, s.current.lines.last?.text == "中断直前。", s.error.contains("入力切断") else { throw Issue("Interruption failed: " + s.phase + ", " + s.error + ", " + s.current.transcript) }
        s.error = ""
        await s.togglePause()
        precondition(s.live && s.selected == interrupted)
        await s.stop()
        let afterStop = Store(path:path)
        precondition(afterStop.recovered.isEmpty && afterStop.current.id == interrupted)
        print("Capture interruption, resume and clean shutdown OK")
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
}
