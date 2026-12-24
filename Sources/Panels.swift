import SwiftUI

struct WindowReader: NSViewRepresentable {
    let s: Store
    var ready: () -> Void = {}
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            s.mainWindow = window
            ready()
        }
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
    func openLauncher() {
        guard !openedLauncher, mainWindow != nil else { return }
        openedLauncher = true
        guard canQuickStart, recovered.isEmpty else { return }
        compact()
    }

    func openFromPanel(_ action: PanelAction) {
        restoreMain()
        panelAction = action
    }

    func fitMini(_ panel: NSPanel) {
        let height: CGFloat = busy ? 58 : 206
        var frame = panel.frame
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        if let area = panel.screen?.visibleFrame {
            frame.origin.y = max(area.minY, frame.origin.y)
        }
        panel.setFrame(frame, display:true)
    }

    func compact() {
        guard mini == nil, let window = mainWindow ?? NSApp.mainWindow else { return }
        if !recording && panel != nil { overlay() }
        mainWindow = window
        mini = floating(Mini(s:self),width:414,height:busy ? 58 : 206,resize:false)
        window.miniaturize(nil)
    }
    func restoreMain() {
        guard let mini else { return }
        mini.orderOut(nil)
        mini.contentView = nil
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
    var bars = 8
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
            ForEach(0..<bars,id:\.self) { n in
                Capsule().fill(level > Double(n)/Double(bars) ? Color.mint : Color.secondary.opacity(0.24))
                    .frame(width:4,height:12)
            }
        }.help(ui(key)).accessibilityLabel(ui(key) + ui(" 音量 ") + String(Int(level*100)))
    }
}

#if WHISPER
struct EnginePicker: View {
    @Bindable var s: Store
    var body: some View {
        Picker(ui("音声認識"),selection:$s.recognizer) {
            ForEach(s.availableEngines,id: \.self) { engine in
                Text(ui(engine.rawValue)).tag(engine)
            }
        }.pickerStyle(.menu).disabled(s.turbo.running)
            .help(ui("音声認識") + " · " + ui(s.recognizer.rawValue))
    }
}
#endif

struct Mini: View {
    @Bindable var s: Store
    var body: some View {
        VStack(spacing:12) {
            if s.recording {
                HStack(spacing:6) {
                    Circle().fill(s.paused ? .orange : .red).frame(width:9,height:9)
                    RecordingTime(s:s).font(.headline.monospacedDigit())
                    if s.paused {
                        Text(ui("一時停止中")).font(.callout.bold()).foregroundStyle(.orange).fixedSize()
                    } else {
                        Meters(s:s,bars:4)
                    }
                    Spacer()
                    Button { s.overlay() } label: {
                        Image(systemName:s.panel == nil ? "captions.bubble" : "captions.bubble.fill")
                            .foregroundStyle(s.panel == nil ? Color.white : .mint)
                    }.help(s.panel == nil ? ui("字幕を表示") : ui("字幕を閉じる"))
                        .accessibilityLabel(s.panel == nil ? ui("字幕を表示") : ui("字幕を閉じる"))
                    Button { Task { await s.togglePause() } } label: {
                        Image(systemName:s.paused ? "play.fill" : "pause.fill")
                    }.help(s.paused ? ui("再開") : ui("一時停止")).accessibilityLabel(s.paused ? ui("再開") : ui("一時停止"))
                    Button { Task { await s.stop() } } label: {
                        Label(ui("終了"),systemImage:"stop.fill").fixedSize().padding(.horizontal,9).frame(height:28)
                            .background(Color(red:0.78,green:0.18,blue:0.2),in:Capsule())
                    }.buttonStyle(.plain).accessibilityLabel(ui("収録を終了"))
                    expand
                }
            } else if s.busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(ui(s.phase))
                    Spacer()
                    if s.preparing { Button(ui("取り消す")) { s.cancelStartup() } }
                    expand
                }
            } else {
                HStack(spacing:8) {
                    Image(systemName:"waveform").foregroundStyle(.mint)
                    Text("TranscribeBar").font(.headline)
                    Spacer()
                    #if WHISPER
                    EnginePicker(s:s).labelsHidden().controlSize(.small).fixedSize()
                    #endif
                    Button { s.openFromPanel(.settings) } label: { Image(systemName:"gearshape") }
                        .help(ui("設定")).accessibilityLabel(ui("設定")).buttonStyle(.plain)
                }
                HStack(spacing:3) {
                    input(ui("マイク"),"mic.fill",0)
                    input(ui("PC音声"),"speaker.wave.2.fill",2)
                    input(ui("両方"),"waveform",1)
                }.padding(3).background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:11))
                HStack {
                    Picker(ui("発話言語"),selection:$s.language) {
                        ForEach(languages.keys.sorted(),id:\.self) { Text(languages[$0]!).tag($0) }
                    }.labelsHidden().fixedSize()
                    Toggle(ui("字幕"),isOn:$s.showCaptions).toggleStyle(.switch).controlSize(.small).tint(.mint)
                    Spacer()
                    Button { s.openFromPanel(.configure) } label: {
                        Label(ui("詳細設定"),systemImage:"slider.horizontal.3").font(.callout)
                    }.buttonStyle(.plain).foregroundStyle(.mint)
                }
                Button { Task { await s.toggleRecording() } } label: {
                    Label(ui("文字起こしを開始"),systemImage:"record.circle").font(.headline)
                        .frame(maxWidth:.infinity,minHeight:30)
                }.buttonStyle(Solid(color:Color(red:0.03,green:0.5,blue:0.41)))
                    .help(ui("参加者の同意を得て開始してください。PC音声には通知も含まれます。"))
                HStack {
                    Button(ui("履歴を開く"),systemImage:"clock") { s.restoreMain() }
                    Spacer()
                    Button(ui("音声ファイルを読み込む"),systemImage:"waveform.badge.plus") { s.openFromPanel(.load) }
                }.buttonStyle(.plain).font(.callout)
            }
        }.padding(.horizontal,18).frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(ink.opacity(0.98),in:RoundedRectangle(cornerRadius:18))
            .foregroundStyle(.white)
            .onChange(of:s.busy) { if let panel = s.mini { s.fitMini(panel) } }
            .onChange(of:s.saveFailure) { if !s.saveFailure.isEmpty { s.restoreMain() } }
            .onChange(of:s.error) { if !s.error.isEmpty { s.restoreMain() } }
    }

    private func input(_ name:String,_ icon:String,_ mode:Int) -> some View {
        Button { s.mode = mode } label: {
            Label(name,systemImage:icon).font(.callout.bold())
                .frame(maxWidth:.infinity,minHeight:30)
                .foregroundStyle(s.mode == mode ? ink : Color.white)
                .background(s.mode == mode ? Color.mint : .clear,in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(s.mode == mode ? .isSelected : [])
    }

    private var expand: some View {
        Button { s.restoreMain() } label: { Image(systemName:"arrow.up.left.and.arrow.down.right") }
            .help(ui("メイン画面に戻る")).accessibilityLabel(ui("メイン画面に戻る"))
    }
}
