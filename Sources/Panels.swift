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
        let p = NSPanel(contentRect: rect, styleMask: resize ? [.borderless,.nonactivatingPanel,.resizable] : [.borderless,.nonactivatingPanel], backing:.buffered,defer:false)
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
        if resize { p.minSize = NSSize(width:410,height:155) }
        p.setFrame(rect,display:true)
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
        if let panel { panel.orderOut(nil); self.panel = nil; return }
        panel = floating(Caption(s:self),width:690,height:211,resize:true)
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

struct Caption: View {
    let s: Store
    @AppStorage("subtitleOpacity") var opacity = 0.72
    @AppStorage("subtitleSize") var size = 18.0
    var body: some View {
        VStack(spacing:10) {
            HStack(spacing:12) {
                Image(systemName:"captions.bubble.fill").foregroundStyle(.mint)
                Text(s.current.demo ? "字幕プレビュー" : s.paused ? "一時停止中" : "ライブ字幕").font(.headline)
                Spacer()
                Button { size = max(13,size-2) } label: { Image(systemName:"textformat.size.smaller") }.help("文字を小さく")
                Button { size = min(36,size+2) } label: { Image(systemName:"textformat.size.larger") }.help("文字を大きく")
                Image(systemName:"circle.lefthalf.filled")
                Slider(value:$opacity,in:0.2...1).frame(width:96).tint(.mint).accessibilityLabel("背景の濃さ")
                Button { s.overlay() } label: { Image(systemName:"xmark.circle.fill").font(.title3) }.accessibilityLabel("字幕を閉じる")
            }
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment:.leading,spacing:8) {
                        ForEach(s.current.lines.suffix(10).filter { $0.origin == nil && $0.source != "メモ" }) { l in
                            line(l.source,l.text,l.translation)
                        }
                        ForEach(s.draft.keys.sorted(),id:\.self) { key in
                            line(key,s.draft[key] ?? "","")
                        }
                        if s.draft.isEmpty && !s.current.lines.contains(where: { $0.origin == nil && $0.source != "メモ" }) { Text(s.paused ? "再開すると字幕が表示されます" : "音声を待っています…") }
                        Color.clear.frame(height:1).id("bottom")
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.defaultScrollAnchor(.bottom)
                    .onChange(of:s.caption) { reader.scrollTo("bottom") }
                    .onChange(of:s.current.lines.last?.id) { reader.scrollTo("bottom") }
                    .onChange(of:s.translating) { reader.scrollTo("bottom") }
            }
        }.buttonStyle(.plain).foregroundStyle(.white).padding(16)
            .background(Color.black.opacity(opacity),in:RoundedRectangle(cornerRadius:18))
    }
    func line(_ name:String,_ text:String,_ translation:String) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:10) {
            Text(name).font(.caption.bold()).foregroundStyle(name == "マイク" ? Color.mint : Color.cyan)
            VStack(alignment:.leading,spacing:4) {
                Text(text).font(.system(size:size,weight:.medium))
                if !translation.isEmpty { Text(translation).font(.system(size:size-1)).foregroundStyle(.mint) }
            }
        }.shadow(radius:2)
    }
}
