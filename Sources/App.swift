import SwiftUI
import UniformTypeIdentifiers

let pine = Color(red: 0.05, green: 0.43, blue: 0.36)
let ink = Color(red: 0.10, green: 0.17, blue: 0.20)
let sub = Color(red: 0.37, green: 0.43, blue: 0.45)
let mist = Color(red: 0.955, green: 0.968, blue: 0.968)
let blue = Color(red: 0.24, green: 0.35, blue: 0.76)

#if !TESTING
@main struct TranscribeBar: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private var s: Store { delegate.store }
    var body: some Scene {
        Window("TranscribeBar", id: "main") {
            Main(s: s, offerGuide:true).frame(minWidth: 1030,minHeight: 660)
                .foregroundStyle(ink).tint(pine).preferredColorScheme(.light)
                .onAppear { NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true) }
        }.windowStyle(.hiddenTitleBar).defaultSize(width: 1220, height: 785)
        MenuBarExtra {
            BarMenu(s: s)
        } label: {
            if s.recording {
                Label(s.phase, systemImage: s.live ? "record.circle.fill" : "pause.circle.fill")
                    .labelStyle(.titleAndIcon)
            } else {
                Image(systemName: s.error.isEmpty && s.saveFailure.isEmpty ? "waveform" : "exclamationmark.triangle")
                    .accessibilityLabel("TranscribeBar")
            }
        }
    }
}

#endif

// Build Markdown on demand, not for every partial caption or meter update.
extension Meeting: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { (meeting: Meeting) in meeting.markdown })
    }
}

struct Solid: ButtonStyle {
    var color = pine
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).padding(.horizontal,14).frame(height: 38)
            .foregroundStyle(.white).background(color.opacity(configuration.isPressed ? 0.7 : 1),in: RoundedRectangle(cornerRadius: 10))
    }
}

struct Main: View {
    @Bindable var s: Store
    var offerGuide = false
    @State private var guide = false
    @State var search = ""
    @State private var library = false
    @State private var organizing:Meeting?
    @State var remove = false
    @State var copied = false
    @State private var exportSnapshot: Meeting?
    @State var name = ""
    @State var note = ""
    @State var question = ""
    @State var editing: Line?
    @State var editingSpeaker: Line?
    @State var showRecognition = false
    @State var carry = Set<UUID>()
    @State var file: URL?
    @State var origin: Line?
    @State var follow = true
    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 222).background(mist)
            Divider()
            VStack(spacing: 0) {
                header
                if !s.saveFailure.isEmpty {
                    HStack {
                        Label(s.saveFailure,systemImage:"exclamationmark.triangle.fill")
                        Spacer()
                        if s.storageAvailable { Button("再試行") { s.retrySave() } }
                    }.padding().background(Color.orange.opacity(0.15))
                }
                if s.recovered.contains(s.selected) {
                    HStack {
                        Label("中断された会議を復元しました。保存済みの内容を確認してください。",systemImage:"clock.arrow.circlepath")
                        Spacer()
                        Button("確認済み") { s.acknowledge(s.selected) }
                    }.padding().background(mist)
                }
                Divider()
                HStack(spacing: 0) {
                    timeline.frame(maxWidth: .infinity)
                    Divider()
                    canvas.frame(minWidth: 330,idealWidth: 370,maxWidth: 400)
                }
            }.background(.white)
        }
        .background(WindowReader(s: s))
        .onAppear {
            if offerGuide && !s.busy && s.error.isEmpty && s.recovered.isEmpty {
                guide = StartPreferences(defaults:.standard).shouldPresent
            }
        }
        .sheet(isPresented:$guide) {
            SetupGuide(mode:s.mode) { choice in
                StartPreferences(defaults:.standard).finish(choice)
                if let choice { s.mode = choice }
                guide = false
            }.interactiveDismissDisabled()
        }
        .onChange(of: s.error) { if !s.error.isEmpty { s.restoreMain() } }
        .sheet(isPresented: $s.settingUp) { settings.onDisappear { s.cancelCheck() } }
        .sheet(item:$exportSnapshot) { snapshot in AIExportSheet(meeting:snapshot) }
        .sheet(isPresented:$showRecognition) { RecognitionSettings(options:s.options) }
        .sheet(isPresented:$library,onDismiss:{ search = "" }) {
            LibraryView(store:s, filter:LibraryFilter(query:search))
        }
        .sheet(item:$organizing) { OrganizationEditor(store:s,meeting:$0) }
        .sheet(item:$editingSpeaker) { SpeakerEditor(store:s,line:$0) }
        .sheet(item: $origin) { item in
            VStack(alignment: .leading, spacing: 16) {
                Text("引き継ぎ元の発言").font(.title2.bold())
                ScrollView {
                    Text(s.context(item)).textSelection(.enabled).lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(width: 430, height: 300)
                Button("閉じる") { origin = nil }.keyboardShortcut(.cancelAction)
            }.padding(24)
        }
        .sheet(item: $editing) { line in
            Editor(line: line) { updated in
                s.changeLine(updated.id) { item in
                    if item.text != updated.text { item.text = updated.text; item.translation = "" }
                }
                editing = nil
            }
        }
        .alert("会議を削除しますか？",isPresented: $remove) {
            Button("キャンセル", role: .cancel) {}
            Button("削除",role: .destructive) { s.remove() }
        }
        .alert("TranscribeBar",isPresented: Binding(get: { !s.error.isEmpty },set: { if !$0 { s.error = "" } })) {
            Button("閉じる") { s.error = "" }
        } message: { Text(s.error) }
        .onChange(of: s.selected) { note = ""; question = ""; follow = s.focus == nil }
    }
    var sidebar: some View {
        VStack(alignment: .leading,spacing: 15) {
            HStack(spacing: 9) {
                AppMark(size:42).frame(width:34,height:34)
                Text("TranscribeBar").font(.system(size: 21,weight: .bold,design: .rounded)).lineLimit(1).minimumScaleFactor(0.8)
            }.padding(.top,34)
            if s.recording {
                HStack {
                    Button { Task { await s.togglePause() } } label: {
                        Label(s.paused ? "再開" : "一時停止", systemImage: s.paused ? "play.fill" : "pause.fill")
                            .frame(maxWidth:.infinity)
                    }.buttonStyle(Solid())
                    Button { Task { await s.stop() } } label: { Label("終了",systemImage: "stop.fill") }.buttonStyle(Solid(color: .red))
                }
            } else if s.busy {
                HStack { ProgressView().controlSize(.small); Text(s.phase) }
                if s.preparing { Button("開始を取り消す") { s.cancelStartup() } }
                if s.importing { Button("ここまでで中断") { s.cancelImport() } }
            } else {
                Button { name = ""; file = nil; carry = []; s.settingUp = true } label: { Label("新しい会議",systemImage: "plus").frame(maxWidth: .infinity) }.buttonStyle(Solid()).keyboardShortcut("n")
                Button {
                    let picker = NSOpenPanel()
                    picker.allowedContentTypes = [.audio]
                    picker.allowsMultipleSelection = false
                    if picker.runModal() == .OK, let url = picker.url {
                        file = url
                        name = url.deletingPathExtension().lastPathComponent
                        carry = []
                        s.settingUp = true
                    }
                } label: {
                    Label("録音を読み込む",systemImage: "waveform.badge.plus").frame(maxWidth: .infinity)
                }.buttonStyle(.plain).foregroundStyle(pine)
            }
            if !s.busy {
                Button { showRecognition = true } label: {
                    Label("辞書と話者",systemImage:"book.closed").frame(maxWidth:.infinity)
                }.buttonStyle(.plain).foregroundStyle(pine)
            }
            if !s.busy || s.recording {
                Button { s.compact() } label: {
                    Label("ミニ操作パネル",systemImage: "rectangle.compress.vertical").frame(maxWidth: .infinity)
                }.keyboardShortcut("m",modifiers:[.command,.shift]).controlSize(.large)
            }
            if s.live { Meters(s: s) }
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("会議・発言を検索",text: $search).textFieldStyle(.plain)
                    .onSubmit { if !s.busy { library = true } }
                if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain) }
            }.foregroundStyle(sub).padding(10).background(.white,in: RoundedRectangle(cornerRadius: 9))
            if s.translating > 0 { Text("翻訳中・残り \(s.translating) 件").foregroundStyle(pine) }
            if !s.busy {
                Button { library = true } label: {
                    HStack {
                        Image(systemName:"books.vertical")
                        Text("全文検索・タスク・AI").font(.callout.bold())
                        Spacer()
                        Text("⌘F").font(.caption)
                    }.foregroundStyle(pine).padding(9).background(pine.opacity(0.08),in:RoundedRectangle(cornerRadius:9))
                }.buttonStyle(.plain).keyboardShortcut("f")
            }
            Text("会議履歴").font(.caption.bold()).foregroundStyle(sub)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(s.meetings.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.lines.contains {
                        $0.text.localizedCaseInsensitiveContains(search) || $0.displaySource.localizedCaseInsensitiveContains(search)
                    } }) { m in
                        Button { s.select(m.id) } label: {
                            VStack(alignment: .leading,spacing: 6) {
                                Text((s.recovered.contains(m.id) ? "復元・" : "") + m.title).fontWeight(.medium).lineLimit(1)
                                Text(m.demo ? "サンプル" : m.date.formatted()).font(.caption).foregroundStyle(sub)
                                if m.folder != nil || m.tags != nil {
                                    Text(([m.folder].compactMap { $0 } + (m.tags ?? []).map { "#" + $0 }).joined(separator:"  "))
                                        .lineLimit(1).font(.caption).foregroundStyle(pine)
                                }
                            }.padding(11).frame(maxWidth: .infinity,alignment: .leading)
                                .background(m.id == s.selected ? pine.opacity(0.10) : .clear,in: RoundedRectangle(cornerRadius: 9))
                        }.buttonStyle(.plain).disabled(s.busy)
                            .contextMenu { Button("フォルダとタグ…") { organizing = m } }
                    }
                }
            }
            Divider()
            if !s.busy {
                Button { guide = true } label: {
                    Label("初期設定と権限",systemImage:"slider.horizontal.3")
                }.buttonStyle(.plain).foregroundStyle(pine)
            }
            Label(!s.saveFailure.isEmpty ? "保存できません" : (s.saving ? "保存中…" : "このMacに自動保存"),
                  systemImage: !s.saveFailure.isEmpty ? "exclamationmark.triangle" : "lock.fill").font(.callout).foregroundStyle(sub).padding(.bottom,16)
        }.padding(.horizontal,16)
    }
    var header: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    if s.current.demo { Text("サンプル").foregroundStyle(pine).bold() }
                    if s.busy { Text(s.phase).foregroundStyle(.red).bold() }
                    if s.recording { RecordingTime(s:s) }
                    else { Text(s.current.date.formatted()).foregroundStyle(sub) }
                }.font(.callout)
                TextField("会議名",text: Binding(get:{ s.current.title }, set:s.rename)).font(.system(size: 23,weight: .bold)).textFieldStyle(.plain)
            }
            if s.clickThrough {
                Button("クリック透過を解除") { s.clickThrough = false }
            } else if s.recording || s.current.demo || s.importing || s.panel != nil {
                Button { s.overlay() } label: { Label(s.panel != nil ? "字幕を閉じる" : (s.current.demo ? "字幕プレビュー" : "字幕"),systemImage: "captions.bubble") }.help("共有画面に映る場合があります")
            }
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(s.current.markdown,forType: .string)
                copied = true
                Task { try? await Task.sleep(for: .seconds(1.6)); copied = false }
            } label: { Label(copied ? "コピー済み" : "議事録コピー",systemImage: copied ? "checkmark" : "doc.on.doc") }.controlSize(.large)
                .help("未マスクの議事録をMarkdownでコピーします")
            Menu {
                Button("外部AI用に書き出す…",systemImage:"doc.text.magnifyingglass") { exportSnapshot = s.current }
                Divider()
                ForEach(Output.allCases.filter { $0 != .ai },id: \.self) { type in
                    Button(type.rawValue + "…") { export(type) }
                }
            } label: { Label("書き出す",systemImage: "square.and.arrow.down") }.fixedSize().controlSize(.large)
            Menu {
                Button("フォルダとタグ…",systemImage:"folder") { organizing = s.current }
                ShareLink(item:s.current, preview: SharePreview(s.current.title)) { Text("共有…") }
                Divider()
                Button("会議を削除",role: .destructive) { remove = true }.disabled(s.busy)
            } label: { Image(systemName: "ellipsis.circle").font(.title2) }.menuStyle(.borderlessButton).fixedSize()
        }.padding(.horizontal,26).padding(.vertical,22)
    }
    func export(_ type: Output) {
        do {
            let content = try s.current.output(type)
            let save = NSSavePanel()
            save.nameFieldStringValue = s.current.filename(type)
            save.message = "確定済みの内容を保存します。個人情報はマスクされません。"
            if save.runModal() == .OK, let url = save.url {
                try content.write(to:url,atomically:true,encoding:.utf8)
            }
        } catch { s.error = error.localizedDescription }
    }
    var timeline: some View {
        VStack(spacing: 0) {
            HStack {
                Label("文字起こし",systemImage: "text.alignleft").font(.title3.bold())
                Spacer()
                if s.busy { Toggle("自動追従",isOn: $follow).toggleStyle(.switch).controlSize(.small) }
                else { Text("\(s.current.lines.count) 件").foregroundStyle(sub) }
            }.padding(22)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading,spacing: 6) {
                        ForEach(s.current.lines) { l in
                            row(l).id(l.id)
                        }
                        ForEach(s.draft.keys.sorted(),id: \.self) { key in
                            Text(key + "　" + (s.draft[key] ?? "")).foregroundStyle(sub).padding()
                        }
                        if s.current.lines.isEmpty && s.draft.isEmpty {
                            Text(s.paused ? "一時停止中" : s.busy ? "音声を待っています…" : "ここに発言やメモが表示されます").foregroundStyle(sub).padding()
                        }
                        Color.clear.frame(height: 1).id("end")
                    }.padding(.horizontal,12)
                }
                .onChange(of: s.focus) {
                    if let id = s.focus { follow = false; withAnimation { reader.scrollTo(id, anchor: .center) } }
                }
                .onChange(of:s.libraryJump) {
                    if let id = s.focus { follow = false; reader.scrollTo(id,anchor:.center) }
                }
                .onChange(of: s.caption) { if follow { reader.scrollTo("end") } }
                .onChange(of: follow) { if follow { s.focus = nil; reader.scrollTo("end") } }
                .onChange(of: s.selected) {
                    if let id = s.focus { reader.scrollTo(id,anchor:.center) }
                    else if let first = s.current.lines.first { reader.scrollTo(first.id,anchor:.top) }
                }
            }
            HStack {
                Image(systemName: "square.and.pencil").foregroundStyle(sub)
                TextField("メモを追加",text: $note).textFieldStyle(.plain).onSubmit(addNote)
                Button(action: addNote) { Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(pine) }.buttonStyle(.plain)
            }.padding(13).background(mist,in: RoundedRectangle(cornerRadius: 12)).padding(20)
        }
    }
    func addNote() {
        guard !note.isEmpty else { return }
        let t = s.recording ? s.elapsed : (s.current.lines.last?.seconds ?? 0)
        let l = Line(source: "メモ",seconds: t,text: note,kind: Kind.detect(note) ?? .note)
        s.insertLines([l],at:s.current.lines.count)
        note = ""
        s.focus = l.id
    }
    func row(_ l: Line) -> some View {
        let c = l.source == "PC音声" ? blue : pine
        return HStack(alignment: .top,spacing: 12) {
            Image(systemName: l.source == "PC音声" ? "speaker.wave.2.fill" : (l.source == "マイク" ? "mic.fill" : "pencil")).foregroundStyle(c).frame(width: 30,height: 30).background(c.opacity(0.1),in: Circle())
            VStack(alignment: .leading,spacing: 7) {
                HStack {
                    Text(l.displaySource).fontWeight(.semibold).foregroundStyle(c).lineLimit(1).help(l.displaySource)
                    Text(stamp(l.seconds)).monospacedDigit().font(.caption).foregroundStyle(sub)
                    Spacer()
                    Menu {
                        ForEach(Kind.allCases,id: \.self) { k in
                            Button(k.rawValue) { setKind(l,k) }
                        }
                        Button("分類を外す") { setKind(l,nil) }
                        Button("発言を編集") { editing = l }
                        if l.origin == nil && l.source != "メモ" {
                            Button("話者を編集…") { editingSpeaker = l }
                        }
                    } label: { Image(systemName: l.kind?.icon ?? "ellipsis").foregroundStyle(l.kind == nil ? sub : pine) }.menuStyle(.borderlessButton).fixedSize()
                }
                if l.origin != nil {
                    Button("引き継ぎ元の発言を見る") { origin = l }.buttonStyle(.link)
                }
                Text(l.text).font(.system(size: 14)).lineSpacing(5).textSelection(.enabled)
                if let original = l.recognizedText, original != l.text {
                    DisclosureGroup("辞書補正前の文") {
                        Text(original).textSelection(.enabled)
                        Button("元の文に戻す") {
                            s.changeLine(l.id) { $0.text = original; $0.translation = ""; $0.recognizedText = nil }
                        }
                    }.font(.caption).foregroundStyle(sub)
                }
                if !l.translation.isEmpty { Text(l.translation).foregroundStyle(pine).textSelection(.enabled) }
            }
        }.padding(12).background(s.focus == l.id ? Color.yellow.opacity(0.18) : .clear,in: RoundedRectangle(cornerRadius: 12))
    }
    func setKind(_ l: Line,_ k: Kind?) {
        s.changeLine(l.id) { $0.kind = k }
    }
    var canvas: some View {
        VStack(spacing: 0) {
            Picker("",selection: $s.tab) {
                Label("議事録",systemImage: "doc.text").tag(0)
                Label("AI チャット",systemImage: "sparkles").tag(1)
            }.labelsHidden().pickerStyle(.segmented).controlSize(.large).padding(18)
            if s.tab == 0 {
                ScrollView {
                    VStack(alignment: .leading,spacing: 22) {
                        VStack(alignment: .leading,spacing: 10) {
                            HStack {
                                Label("AI要約",systemImage: "sparkles").bold().foregroundStyle(pine)
                                Spacer()
                                if s.aiAvailable {
                                    Picker("要約の形式",selection:Binding(get:{ s.current.summaryMode },set:s.chooseSummary)) {
                                        ForEach(SummaryTemplate.allCases.filter { $0 != .custom },id: \.self) {
                                            Text($0.rawValue).tag($0)
                                        }
                                    }.labelsHidden().fixedSize().disabled(s.summarizing).help("形式を切り替えて要約を作り直す")
                                }
                                if s.summarizing { ProgressView().controlSize(.small).help("要約を更新しています") }
                                else if s.aiAvailable { Button { s.summarize(refresh: true) } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain).help("要約を更新") }
                            }
                            Text(s.current.summary.isEmpty ? (s.aiAvailable ? "発言6件ごとと終了時に要約します。" : "AI要約には Apple Intelligence が必要です。下の分類はキーワードによる候補です。") : s.current.summary).lineSpacing(5).textSelection(.enabled)
                            Button("外部AI用に書き出す…",systemImage:"doc.text.magnifyingglass") {
                                exportSnapshot = s.current
                            }.buttonStyle(.link).foregroundStyle(pine)
                        }.padding(16).background(pine.opacity(0.075),in: RoundedRectangle(cornerRadius: 13))
                        ForEach(Kind.allCases,id: \.self) { k in group(k) }
                        Text("自動分類は候補です。発言の右上から変更できます。").font(.caption).foregroundStyle(sub)
                    }.padding(.horizontal,20).padding(.bottom,20)
                }
            } else { chat }
        }.background(mist.opacity(0.48))
    }
    @ViewBuilder func group(_ k: Kind) -> some View {
        let items = s.current.lines.filter { $0.kind == k }
        let color = k == .question ? Color.orange : (k == .task ? blue : pine)
        if k != .note || !items.isEmpty {
            VStack(alignment: .leading,spacing: 10) {
                HStack {
                    Image(systemName: k.icon).foregroundStyle(color)
                    Text(k.rawValue).font(.headline)
                    Text(String(items.count)).foregroundStyle(sub).font(.caption)
                }
                if items.isEmpty { Text("まだありません").foregroundStyle(sub).font(.callout) }
                ForEach(items) { l in
                    HStack(alignment: .top,spacing: 9) {
                        if k == .task {
                            Button {
                                s.changeLine(l.id) { $0.done.toggle() }
                            } label: { Image(systemName: l.done ? "checkmark.square.fill" : "square").font(.title3).foregroundStyle(blue) }.buttonStyle(.plain)
                        }
                        Button {
                            if s.focus == l.id { s.focus = nil; Task { @MainActor in s.focus = l.id } }
                            else { s.focus = l.id }
                        } label: {
                            VStack(alignment: .leading,spacing: 9) {
                                Text(l.text).lineSpacing(4).strikethrough(l.done && k == .task).multilineTextAlignment(.leading)
                                Label(l.label,systemImage: "arrow.up.left").font(.caption).foregroundStyle(sub)
                            }.frame(maxWidth: .infinity,alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("元の発言に移動")
                    }.padding(13).background(.white,in: RoundedRectangle(cornerRadius: 11)).overlay(RoundedRectangle(cornerRadius: 11).stroke(ink.opacity(0.08)))
                }
            }
        }
    }
    var chat: some View {
        VStack(alignment: .leading,spacing: 12) {
            Text(s.aiAvailable ? "この会議の要約と直近の発言を参照します。" : "システム設定で Apple Intelligence を有効にしてください。").foregroundStyle(sub)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(s.current.chat.indices,id: \.self) { i in
                            Text(s.current.chat[i]).textSelection(.enabled).padding(12)
                                .background(s.chatFocus == i ? Color.yellow.opacity(0.18) : .white,in: RoundedRectangle(cornerRadius: 12)).id(i)
                        }
                        if s.aiBusy { ProgressView().controlSize(.small) }
                    }.frame(maxWidth: .infinity,alignment: .leading)
                }.onChange(of:s.libraryJump,initial:true) {
                    if let index = s.chatFocus { reader.scrollTo(index,anchor:.center) }
                }.onChange(of: s.current.chat.count) {
                    if s.chatFocus == nil { reader.scrollTo(s.current.chat.count-1) }
                }
            }
            Button("次に確認すべきことは？") { s.ask("次に確認すべきことは？") }
            Button("次の発言を提案") { s.ask("次の発言を一文で提案してください") }
            HStack {
                TextField("この会議について質問",text: $question).onSubmit(send)
                Button(action: send) { Image(systemName: "arrow.up") }
            }.controlSize(.large)
        }.disabled(!s.aiAvailable || s.aiBusy).padding(18)
    }
    func send() { s.ask(question); question = "" }
    var settings: some View {
        VStack(alignment: .leading,spacing: 18) {
            Text(file == nil ? "新しい会議" : "録音を文字起こし").font(.title.bold())
            if let file { Label(file.lastPathComponent,systemImage: "waveform").lineLimit(1) }
            TextField("会議名（任意）",text: $name).controlSize(.large)
            if file == nil {
                Picker("音声",selection: $s.mode) {
                    Text("対面・マイク").tag(0)
                    Text("マイク ＋ PC音声").tag(1)
                    Text("PC音声のみ").tag(2)
                }.pickerStyle(.segmented).disabled(s.checking)
                HStack {
                    Button(s.checking ? "確認を停止" : "音量を確認（15秒）") {
                        if s.checking { s.cancelCheck(); s.checkMessage = "" }
                        else { s.checkInput() }
                    }
                    if s.checking { Meters(s:s) }
                    Text(s.checkMessage.isEmpty && !s.checking ? "確認中は文字起こしも保存もしません" : s.checkMessage).font(.caption).foregroundStyle(sub).lineLimit(3)
                }
            }
            HStack {
                Picker("発話",selection: $s.language) {
                    ForEach(languages.keys.sorted(),id: \.self) { key in Text(languages[key]!).tag(key) }
                }
                Picker("翻訳",selection: $s.target) {
                    Text("なし").tag("")
                    ForEach(languages.keys.sorted(),id: \.self) { key in Text(languages[key]!).tag(key) }
                }
            }
            if file == nil { Toggle("開始と同時に半透明の字幕を表示",isOn: $s.showCaptions) }
            if s.options.speakers || (s.options.enabled && !s.options.rules.isEmpty) {
                Label("辞書 " + String(s.options.enabled ? s.options.rules.count : 0) + " 件  ・  話者推定 " + (s.options.speakers ? "オン" : "オフ"),systemImage:"book.closed").foregroundStyle(pine)
            }
            if !s.current.demo && !s.current.open.isEmpty {
                Text("「\(s.current.title)」から引き継ぐ宿題").font(.headline).lineLimit(1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(s.current.open) { item in
                            Toggle(item.text,isOn: Binding(get: { carry.contains(item.id) }, set: { flag in
                                if flag { carry.insert(item.id) } else { carry.remove(item.id) }
                            }))
                        }
                    }.frame(maxWidth: .infinity,alignment: .leading)
                }.frame(maxHeight: 96)
            }
            Divider()
            Label("文字起こしはこのMacで処理します", systemImage: "lock.fill").foregroundStyle(pine).bold()
            Text("参加者の同意を得て利用してください。アプリは音声を保存しません。初回は認識モデルを取得します。翻訳には両言語のダウンロードが必要です。").lineSpacing(4)
            if file == nil {
                if s.mode != 0 { Text("PC音声にはYouTubeや通知など、このMacの再生音が含まれます。画面とシステムオーディオの収録権限が必要です。").foregroundStyle(.orange) }
                Text("画面を閉じても収録は続きます。メニューバーから終了できます。画面共有には字幕が映る場合があります。").foregroundStyle(sub)
            }
            HStack {
                Spacer()
                Button("キャンセル") { s.cancelCheck(); s.settingUp = false }.keyboardShortcut(.cancelAction)
                Button(file == nil ? "収録を開始" : "文字起こしを開始") {
                    let items = s.current.carryForward(carry)
                    s.settingUp = false
                    search = ""
                    Task { await s.endCheck(); await s.start(name, file: file, items: items) }
                }.buttonStyle(Solid()).keyboardShortcut(.defaultAction)
            }
        }.frame(width: 445).padding(28).onAppear { s.checkMessage = "" }
    }
}

struct Editor: View {
    @State var line: Line
    var save: (Line) -> Void
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack {
            TextEditor(text: $line.text).frame(width: 390,height: 140)
            HStack {
                Spacer()
                Button("キャンセル") { dismiss() }
                Button("保存") { save(line) }.disabled(line.text.isEmpty)
            }
        }.padding()
    }
}
