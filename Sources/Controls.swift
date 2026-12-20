import SwiftUI
import Carbon.HIToolbox

// Register only these two combinations. No keyboard monitoring or Accessibility permission.
@Observable @MainActor final class Shortcuts {
    private var handler: EventHandlerRef?
    private var keys: [EventHotKeyRef] = []
    private var held = Set<UInt32>()
    private weak var store: Store?
    var enabled: Bool { keys.count == 2 }
    var failure = ""
    private static let signature: OSType = 0x54426172 // TBar

    func setEnabled(_ value: Bool, store: Store) {
        failure = ""
        unregister()
        guard value else { return }
        self.store = store
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr else { return OSStatus(eventNotHandledErr) }
            return MainActor.assumeIsolated {
                guard key.signature == Shortcuts.signature else { return OSStatus(eventNotHandledErr) }
                let target = Unmanaged<Shortcuts>.fromOpaque(context).takeUnretainedValue()
                target.handle(key.id, pressed: GetEventKind(event) == UInt32(kEventHotKeyPressed))
                return noErr
            }
        }, 2, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard result == noErr else { failure = ui("ショートカットを登録できません"); return }
        for (index,code) in [kVK_ANSI_R,kVK_ANSI_P].enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(index+1))
            let result = RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey | cmdKey),
                                             id, GetApplicationEventTarget(), 0, &ref)
            guard result == noErr, let ref else {
                unregister()
                failure = ui("キーを登録できません。他のアプリとの競合を確認してください。")
                return
            }
            keys.append(ref)
        }
    }
    private func handle(_ id: UInt32, pressed: Bool) {
        guard pressed else { held.remove(id); return }
        guard held.insert(id).inserted, let store else { return }
        Task {
            if id == 1 { await store.toggleRecording() }
            if id == 2 { await store.togglePause() }
        }
    }
    private func unregister() {
        keys.forEach { UnregisterEventHotKey($0) }
        keys = []
        held.removeAll()
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }
    isolated deinit {
        for key in keys { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}

struct RecordingTime: View {
    let s: Store
    var body: some View {
        Group {
            if s.paused { Text(stamp(s.elapsed)) }
            else { Text(s.started, style: .timer) }
        }.monospacedDigit().fixedSize()
    }
}

struct BarMenu: View {
    @Bindable var s: Store
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Text(s.busy ? ui(s.phase) : "TranscribeBar")
        if !s.error.isEmpty { Text(s.error) }
        else if !s.saveFailure.isEmpty { Text(s.saveFailure) }
        if s.recording {
            Button(s.paused ? ui("再開") : ui("一時停止")) { Task { await s.togglePause() } }
            Button(s.panel == nil ? ui("字幕を表示") : ui("字幕を閉じる")) { s.overlay() }
            Button(ui("収録を終了")) { Task { await s.stop() } }
        } else if s.preparing {
            Button(ui("開始を取り消す")) { s.cancelStartup() }
        } else if s.importing {
            Button(ui("ここまでで中断")) { s.cancelImport() }
        } else if !s.busy {
            Button(ui("収録を開始（") + s.inputName + (AppLanguage.english ? ")" : "）")) { Task { await s.toggleRecording() } }
                .disabled(!s.canQuickStart)
            Menu(ui("音声と字幕")) {
                Picker(ui("入力"), selection: $s.mode) {
                    Text(ui("マイク")).tag(0)
                    Text(ui("マイク＋PC音声")).tag(1)
                    Text(ui("PC音声")).tag(2)
                }
                #if WHISPER
                Picker(ui("音声認識"), selection: $s.recognizer) {
                    ForEach(SpeechEngine.allCases, id: \.self) { Text(ui($0.rawValue)).tag($0) }
                }
                #endif
                Picker(ui("発話"), selection: $s.language) {
                    ForEach(languages.keys.sorted(), id: \.self) { key in Text(languages[key]!).tag(key) }
                }
                Toggle(ui("開始時に字幕を表示"), isOn: $s.showCaptions)
            }.disabled(!s.canQuickStart)
        }
        if s.panel != nil {
            Divider()
            Toggle(ui("字幕をクリック透過"), isOn:$s.clickThrough)
            Button(ui("字幕の位置とサイズをリセット")) { s.resetCaptionFrame() }
            if !s.recording { Button(ui("字幕を閉じる")) { s.overlay() } }
        }
        Divider()
        Button(ui("メイン画面を開く")) {
            if s.mini != nil { s.restoreMain() }
            else {
                openWindow(id: "main")
                s.mainWindow?.deminiaturize(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        Menu(ui("グローバルショートカット")) {
            Toggle(ui("有効にする"), isOn: Binding(get: { s.shortcuts.enabled }, set: { value in
                s.shortcuts.setEnabled(value, store: s)
                UserDefaults.standard.set(s.shortcuts.enabled, forKey: "globalShortcuts")
            }))
            Text(ui("⌃⌥⌘R　収録開始・終了"))
            Text(ui("⌃⌥⌘P　一時停止・再開"))
            if !s.shortcuts.failure.isEmpty { Text(s.shortcuts.failure) }
        }
        Divider()
        Button(ui("TranscribeBarを終了")) { NSApp.terminate(nil) }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let store:Store = {
        let store = Store()
        store.mode = StartPreferences(defaults:.standard).mode
        return store
    }()
    func applicationDidFinishLaunching(_ notification: Notification) {
        if UserDefaults.standard.bool(forKey: "globalShortcuts") {
            store.shortcuts.setEnabled(true, store: store)
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        OllamaRuntime.shared.stop()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if store.busy && !store.recording {
            store.cancelStartup()
            store.cancelImport()
            NSSound.beep()
            return .terminateCancel
        }
        store.cancelCheck()
        guard store.recording || store.hasUnsavedChanges else { return .terminateNow }
        store.quitting = true
        Task {
            await store.stop()
            await store.flush()
            var quit = true
            if store.hasUnsavedChanges {
                let alert = NSAlert()
                alert.messageText = ui("保存できていない変更があります")
                alert.informativeText = ui("終了すると未保存の内容が失われます。メイン画面から保存を再試行するか、議事録を書き出してください。")
                alert.addButton(withTitle:ui("戻る"))
                alert.addButton(withTitle:ui("保存せず終了"))
                quit = alert.runModal() == .alertSecondButtonReturn
            }
            if !quit { store.quitting = false }
            sender.reply(toApplicationShouldTerminate: quit)
        }
        return .terminateLater
    }
}
