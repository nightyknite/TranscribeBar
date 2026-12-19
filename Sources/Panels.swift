import SwiftUI

struct WindowReader: NSViewRepresentable {
    let s: Store
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { s.mainWindow = view.window }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

extension Store {
    private func floating<V: View>(_ view: V, width: CGFloat, height: CGFloat, resize: Bool) -> NSPanel {
        let area = (mainWindow?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let rect = NSRect(x: resize ? area.midX-width/2 : area.maxX-width-24,
                          y: resize ? area.minY+55 : area.maxY-height-24,width:width,height:height)
        let p = resize ? CaptionPanel(contentRect:rect, styleMask:[.borderless,.nonactivatingPanel,.resizable], backing:.buffered,defer:false)
                       : NSPanel(contentRect:rect, styleMask:[.borderless,.nonactivatingPanel], backing:.buffered,defer:false)
        p.level = .floating
        p.isMovableByWindowBackground = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        p.hidesOnDeactivate = false
        p.sharingType = .none
        let host = NSHostingView(rootView:view.preferredColorScheme(.dark))
        host.sizingOptions = []
        p.contentView = host
        if let caption = p as? CaptionPanel {
            caption.configure(style:subtitle, initial:rect)
        } else { p.setFrame(rect,display:true) }
        p.orderFrontRegardless()
        return p
    }
    func compact() {
        guard mini == nil, let window = mainWindow ?? NSApp.mainWindow else { return }
        if !recording && panel != nil { overlay() }
        mainWindow = window
        mini = floating(Mini(s:self),width:415,height:98,resize:false)
        window.miniaturize(nil)
    }
    func restoreMain() {
        guard let mini else { return }
        mini.orderOut(nil)
        self.mini = nil
        mainWindow?.deminiaturize(nil)
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    func overlay() {
        if let panel {
            clickThrough = false
            panel.orderOut(nil)
            panel.contentView = nil
            self.panel = nil
            return
        }
        panel = floating(Caption(s:self),width:690,height:subtitle.height,resize:true)
    }
    func resetCaptionFrame() {
        clickThrough = false
        let area = (mainWindow?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        (panel as? CaptionPanel)?.restore(in:area)
    }
}

struct Meters: View {
    let s: Store
    var body: some View {
        HStack(spacing:10) {
            if s.mode != 2 { meter("マイク","mic.fill") }
            if s.mode != 0 { meter("PC音声","speaker.wave.2.fill") }
        }
    }
    func meter(_ key:String,_ icon:String) -> some View {
        let level = s.levels[key] ?? 0
        return HStack(spacing:3) {
            Image(systemName:icon).font(.caption)
            ForEach(0..<8,id:\.self) { n in
                Capsule().fill(level > Double(n)/8 ? Color.mint : Color.secondary.opacity(0.24))
                    .frame(width:4,height:12)
            }
        }.help(key).accessibilityLabel(key + " 音量 " + String(Int(level*100)))
    }
}

struct Mini: View {
    @Bindable var s: Store
    var body: some View {
        VStack(spacing:10) {
            HStack(spacing:10) {
                Image(systemName:"waveform").foregroundStyle(.mint)
                Text("TranscribeBar").bold().lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
                if s.live { Meters(s:s) }
                else if !s.busy {
                    Menu(languages[s.language] ?? "発話") {
                        #if WHISPER
                        Picker("音声認識", selection: $s.recognizer) {
                            ForEach(SpeechEngine.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        Divider()
                        #endif
                        ForEach(languages.keys.sorted(),id:\.self) { key in
                            Button(languages[key]!) { s.language = key }
                        }
                    }.fixedSize()
                    if !s.target.isEmpty { Text("→ " + (languages[s.target] ?? "")) }
                }
                Button { s.restoreMain() } label: { Image(systemName:"arrow.up.left.and.arrow.down.right") }
                    .help("メイン画面に戻る").accessibilityLabel("メイン画面に戻る")
            }
            HStack(spacing:12) {
                if s.recording {
                    Circle().fill(s.paused ? Color.orange : .red).frame(width:9,height:9)
                    RecordingTime(s:s).font(.headline)
                    Spacer()
                    Button { s.overlay() } label: { Image(systemName:s.panel == nil ? "captions.bubble" : "captions.bubble.fill") }
                        .help(s.panel == nil ? "字幕を表示" : "字幕を閉じる")
                    Button { Task { await s.togglePause() } } label: {
                        Label(s.paused ? "再開" : "一時停止", systemImage:s.paused ? "play.fill" : "pause.fill")
                    }
                    Button { Task { await s.stop() } } label: { Label("終了",systemImage:"stop.fill") }.buttonStyle(.borderedProminent).tint(.red)
                } else if s.busy {
                    ProgressView().controlSize(.small)
                    Text(s.phase)
                    Spacer()
                    if s.preparing { Button("取り消す") { s.cancelStartup() } }
                } else {
                    Picker("入力",selection:$s.mode) {
                        Text("マイク").tag(0)
                        Text("PC音声").tag(2)
                        Text("両方").tag(1)
                    }.labelsHidden().pickerStyle(.segmented).frame(width:194)
                    Toggle("字幕",isOn:$s.showCaptions).toggleStyle(.button)
                    Button { Task { await s.start("") } } label: { Label("開始",systemImage:"record.circle") }
                        .buttonStyle(.borderedProminent).tint(pine).help("参加者の同意を得て収録を開始。PC音声は通知も含みます")
                }
            }.frame(height:32)
        }.padding(.horizontal,16).frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(ink.opacity(0.97),in:RoundedRectangle(cornerRadius:18))
            .foregroundStyle(.white)
            .onChange(of:s.error) { if !s.error.isEmpty { s.restoreMain() } }
    }
}
