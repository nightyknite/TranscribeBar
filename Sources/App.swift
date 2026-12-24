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
                Label(ui(s.phase), systemImage: s.live ? "record.circle.fill" : "pause.circle.fill")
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
    @State private var preferences = false
    @State private var details = false
    @State private var optionsHeight: CGFloat = 205
    @State private var sideBySide = false
    @State private var pendingPreference: Preference?
    private enum Preference { case guide, recognition, ai }
    @State private var library = false
    @State private var organizing:Meeting?
    @State var remove = false
    @State var copied = false
    @State private var exportSnapshot: Meeting?
    @State var name = ""
    @State var note = ""
    @State var question = ""
    @State private var chatScope = ChatScope.meeting
    @FocusState private var editingQuestion: Bool
    @State var editing: Line?
    @State var editingSpeaker: Line?
    @State var showRecognition = false
    @State private var showAISettings = false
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
                        if s.storageAvailable { Button(ui("再試行")) { s.retrySave() } }
                    }.padding().background(Color.orange.opacity(0.15))
                }
                if s.recovered.contains(s.selected) {
                    HStack {
                        Label(ui("中断された会議を復元しました。保存済みの内容を確認してください。"),systemImage:"clock.arrow.circlepath")
                        Spacer()
                        Button(ui("確認済み")) { s.acknowledge(s.selected) }
                    }.padding().background(mist)
                }
                Divider()
                if sideBySide {
                    HStack(spacing:0) {
                        timeline.frame(maxWidth:.infinity)
                        Divider()
                        canvas.frame(minWidth:330,idealWidth:370,maxWidth:400)
                    }
                } else {
                    Picker(ui("表示"),selection:Binding(get:{ s.tab == 0 ? 0 : 2 },set:{ s.tab = $0 })) {
                        Text(ui("文字起こし")).tag(0)
                        Text(ui("要約")).tag(2)
                    }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
                        .frame(maxWidth:420).padding(.vertical,12)
                    if s.tab == 0 { timeline } else { canvas }
                }
                Divider()
                outputBar
            }.background(.white)
        }
        .background(WindowReader(s:s) {
            guard offerGuide, !s.openedLauncher, !s.busy, s.error.isEmpty, s.recovered.isEmpty else { return }
            if StartPreferences(defaults:.standard).shouldPresent { guide = true }
            else { s.openLauncher() }
        })
        .sheet(isPresented:$guide,onDismiss:{ if offerGuide { s.openLauncher() } }) {
            SetupGuide(mode:s.mode) { choice in
                StartPreferences(defaults:.standard).finish(choice)
                if let choice { s.mode = choice }
                guide = false
            }.interactiveDismissDisabled()
        }
        .sheet(isPresented:$preferences,onDismiss:openPreference) { preferenceList }
        .onChange(of:s.panelAction) {
            guard let action = s.panelAction else { return }
            s.panelAction = nil
            switch action {
            case .load: pickRecording()
            case .configure: configureMeeting(expanded:true)
            case .settings: preferences = true
            }
        }
        .onChange(of: s.error) { if !s.error.isEmpty { s.restoreMain() } }
        .sheet(isPresented: $s.settingUp) {
            settings.onDisappear {
                s.cancelCheck()
                #if WHISPER
                s.turbo.cancel()
                #endif
            }
        }
        .sheet(item:$exportSnapshot) { snapshot in AIExportSheet(meeting:snapshot) }
        .sheet(isPresented:$showAISettings) { AISettings(store:s) }
        .sheet(isPresented:$showRecognition) { RecognitionSettings(options:s.options) }
        .sheet(isPresented:$library) { LibraryView(store:s) }
        .sheet(item:$organizing) { OrganizationEditor(store:s,meeting:$0) }
        .sheet(item:$editingSpeaker) { SpeakerEditor(store:s,line:$0) }
        .sheet(item: $origin) { item in
            VStack(alignment: .leading, spacing: 16) {
                Text(ui("引き継ぎ元の発言")).font(.title2.bold())
                ScrollView {
                    Text(s.context(item)).textSelection(.enabled).lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(width: 430, height: 300)
                Button(ui("閉じる")) { origin = nil }.keyboardShortcut(.cancelAction)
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
        .alert(ui("会議を削除しますか？"),isPresented: $remove) {
            Button(ui("キャンセル"), role: .cancel) {}
            Button(ui("削除"),role: .destructive) { s.remove() }
        }
        .alert("TranscribeBar",isPresented: Binding(get: { !s.error.isEmpty },set: { if !$0 { s.error = "" } })) {
            if let access = s.errorAccess {
                Button(ui("システム設定を開く")) { access.openSettings() }
                Button(ui("このアプリをFinderで表示")) { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
            }
            Button(ui("閉じる")) { s.error = "" }
        } message: { Text(s.error) }
        .onChange(of: s.selected) { note = ""; question = ""; copied = false; chatScope = .meeting; follow = s.focus == nil }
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
                        Label(s.paused ? ui("再開") : ui("一時停止"), systemImage: s.paused ? "play.fill" : "pause.fill")
                            .frame(maxWidth:.infinity)
                    }.buttonStyle(Solid())
                    Button { Task { await s.stop() } } label: { Label(ui("終了"),systemImage: "stop.fill") }.buttonStyle(Solid(color: .red))
                }
            } else if s.busy {
                HStack { ProgressView().controlSize(.small); Text(ui(s.phase)) }
                if s.preparing { Button(ui("開始を取り消す")) { s.cancelStartup() } }
                if s.importing { Button(ui("ここまでで中断")) { s.cancelImport() } }
            } else {
                Button { configureMeeting(expanded:false) } label: {
                    Label(ui("新しい会議"),systemImage:"plus").frame(maxWidth:.infinity)
                }.buttonStyle(Solid()).keyboardShortcut("n")
                Button(ui("音声ファイルを読み込む"),systemImage:"waveform.badge.plus",action:pickRecording)
                    .buttonStyle(.plain).foregroundStyle(pine)
            }
            if !s.busy || s.recording {
                Button { s.compact() } label: {
                    Label(ui("ミニ操作パネル"),systemImage: "rectangle.compress.vertical").frame(maxWidth: .infinity)
                }.keyboardShortcut("m",modifiers:[.command,.shift]).controlSize(.large)
            }
            if s.live { Meters(s: s) }
            if !s.busy {
                Button { library = true } label: {
                    HStack {
                        Image(systemName:"magnifyingglass")
                        Text(ui("会議・発言を検索"))
                        Spacer()
                        Text("⌘F").font(.caption)
                    }.padding(10).background(.white,in:RoundedRectangle(cornerRadius:9))
                }.buttonStyle(.plain).foregroundStyle(sub).keyboardShortcut("f")
            }
            if s.translating > 0 { Text((AppLanguage.english ? "Translating · \(s.translating) left" : "翻訳中・残り \(s.translating) 件")).foregroundStyle(pine) }
            Text(ui("会議履歴")).font(.caption.bold()).foregroundStyle(sub)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(s.meetings) { m in
                        Button { s.select(m.id) } label: {
                            VStack(alignment: .leading,spacing: 6) {
                                Text((s.recovered.contains(m.id) ? ui("復元・") : "") + m.title).fontWeight(.medium).lineLimit(1)
                                Text(m.demo ? ui("サンプル") : m.date.formatted()).font(.caption).foregroundStyle(sub)
                                if m.folder != nil || m.tags != nil {
                                    Text(([m.folder].compactMap { $0 } + (m.tags ?? []).map { "#" + $0 }).joined(separator:"  "))
                                        .lineLimit(1).font(.caption).foregroundStyle(pine)
                                }
                            }.padding(11).frame(maxWidth: .infinity,alignment: .leading)
                                .background(m.id == s.selected ? pine.opacity(0.10) : .clear,in: RoundedRectangle(cornerRadius: 9))
                        }.buttonStyle(.plain).disabled(s.busy)
                            .contextMenu { Button(ui("フォルダとタグ…")) { organizing = m } }
                    }
                }
            }
            Divider()
            Button(ui("設定"),systemImage:"gearshape") { preferences = true }
                .buttonStyle(.plain).foregroundStyle(pine).keyboardShortcut(",")
            Label(!s.saveFailure.isEmpty ? ui("保存できません") : (s.saving ? ui("保存中…") : ui("このMacに自動保存")),
                  systemImage: !s.saveFailure.isEmpty ? "exclamationmark.triangle" : "lock.fill").font(.callout).foregroundStyle(sub).padding(.bottom,16)
        }.padding(.horizontal,16)
    }
    var header: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    if s.current.demo { Text(ui("サンプル")).foregroundStyle(pine).bold() }
                    if s.busy { Text(ui(s.phase)).foregroundStyle(.red).bold() }
                    if s.generatingTitle {
                        ProgressView().controlSize(.small).accessibilityLabel(ui("会議名を作成中"))
                    }
                    if s.recording { RecordingTime(s:s) }
                    else { Text(s.current.date.formatted()).foregroundStyle(sub) }
                }.font(.callout)
                TextField(ui("会議名"),text: Binding(get:{ s.current.title }, set:s.rename)).font(.system(size: 23,weight: .bold)).textFieldStyle(.plain)
            }
            if s.clickThrough {
                Button(ui("クリック透過を解除")) { s.clickThrough = false }
            } else if s.recording || s.current.demo || s.importing || s.panel != nil {
                Button { s.overlay() } label: { Label(s.panel != nil ? ui("字幕を閉じる") : (s.current.demo ? ui("字幕プレビュー") : ui("字幕")),systemImage: "captions.bubble") }.help(ui("共有画面に映る場合があります"))
            }
            Button { sideBySide.toggle() } label: {
                Image(systemName:sideBySide ? "rectangle" : "rectangle.split.2x1")
            }.help(sideBySide ? ui("タブ表示に戻る") : ui("文字起こしと要約を並べる"))
                .accessibilityLabel(sideBySide ? ui("タブ表示") : ui("並べて表示"))
            Menu {
                Button(ui("フォルダとタグ…"),systemImage:"folder") { organizing = s.current }
                ShareLink(item:s.current, preview: SharePreview(s.current.title)) { Text(ui("共有…")) }
                Divider()
                Button(ui("会議を削除"),role: .destructive) { remove = true }.disabled(s.busy)
            } label: { Image(systemName: "ellipsis.circle").font(.title2) }.menuStyle(.borderlessButton).fixedSize()
        }.padding(.horizontal,26).padding(.vertical,22)
    }
    private func configureMeeting(expanded:Bool) {
        name = ""
        file = nil
        carry = []
        details = expanded
        s.settingUp = true
    }

    private func pickRecording() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.audio]
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        file = url
        name = url.deletingPathExtension().lastPathComponent
        carry = []
        details = false
        s.settingUp = true
    }

    private var preferenceList: some View {
        VStack(alignment:.leading,spacing:16) {
            Text(ui("設定")).font(.title2.bold())
            preference(ui("音声入力と権限"),"mic",.guide).disabled(s.busy)
            preference(ui("辞書と話者"),"book.closed",.recognition).disabled(s.busy)
            preference(ui("AIと自動タイトル"),"sparkles",.ai).disabled(s.aiBusy)
            HStack {
                Spacer()
                Button(ui("閉じる")) { preferences = false }.keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(width:360)
    }

    private func preference(_ text:String,_ icon:String,_ item:Preference) -> some View {
        Button {
            pendingPreference = item
            preferences = false
        } label: {
            HStack {
                Label(text,systemImage:icon)
                Spacer()
                Image(systemName:"chevron.right").foregroundStyle(sub)
            }.padding(12).background(mist,in:RoundedRectangle(cornerRadius:10))
        }.buttonStyle(.plain)
    }

    private func openPreference() {
        switch pendingPreference {
        case .guide: guide = true
        case .recognition: showRecognition = true
        case .ai: showAISettings = true
        case nil: break
        }
        pendingPreference = nil
    }

    private var outputBar: some View {
        let hasSpeech = s.current.hasSpeech
        let needsSpeech = ui("発言が確定すると利用できます。メモは議事録形式で保存できます。")
        return HStack(spacing:14) {
            Button {
                do {
                    let text = try s.current.output(.text)
                    NSPasteboard.general.clearContents()
                    guard NSPasteboard.general.setString(text,forType:.string) else {
                        throw Issue(ui("コピーできませんでした"))
                    }
                    copied = true
                    Task { try? await Task.sleep(for:.seconds(1.6)); copied = false }
                } catch { s.error = error.localizedDescription }
            } label: {
                Label(copied ? ui("コピー済み") : ui("文字起こしをコピー"),systemImage:copied ? "checkmark" : "doc.on.doc")
            }.disabled(!hasSpeech).help(hasSpeech ? ui("文字起こしをコピー") : needsSpeech)
            Menu {
                Button(ui("文字起こし（TXT）…")) { export(.text) }.disabled(!hasSpeech)
                Button(ui("議事録（Markdown）…")) { export(.notes) }
                Button(ui("字幕（SRT）…")) { export(.subtitles) }.disabled(!hasSpeech)
                Button(ui("発言データ（JSON）…")) { export(.data) }.disabled(!hasSpeech)
                Divider()
                Button(ui("議事録をコピー")) {
                    NSPasteboard.general.clearContents()
                    if !NSPasteboard.general.setString(s.current.markdown,forType:.string) {
                        s.error = ui("コピーできませんでした")
                    }
                }
            } label: { Label(ui("書き出し"),systemImage:"square.and.arrow.down") }.fixedSize()
            Spacer()
            Button(ui("外部AI用にコピー…"),systemImage:"doc.text.magnifyingglass") { exportSnapshot = s.current }
                .disabled(!hasSpeech)
                .help(hasSpeech ? ui("要約の依頼文と発言を確認してコピー・保存") : needsSpeech)
        }.controlSize(.large).padding(.horizontal,22).padding(.vertical,14)
    }

    func export(_ type: Output) {
        do {
            let content = try s.current.output(type)
            let save = NSSavePanel()
            save.nameFieldStringValue = s.current.filename(type)
            save.message = ui("確定済みの内容を保存します。個人情報はマスクされません。")
            if save.runModal() == .OK, let url = save.url {
                try content.write(to:url,atomically:true,encoding:.utf8)
            }
        } catch { s.error = error.localizedDescription }
    }
    var timeline: some View {
        VStack(spacing: 0) {
            if sideBySide || s.busy {
                HStack {
                    Label(ui("文字起こし"),systemImage: "text.alignleft").font(.title3.bold())
                    Spacer()
                    if s.busy { Toggle(ui("自動追従"),isOn: $follow).toggleStyle(.switch).controlSize(.small) }
                    else { Text((AppLanguage.english ? "\(s.current.lines.count) entries" : "\(s.current.lines.count) 件")).foregroundStyle(sub) }
                }.padding(18)
            }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading,spacing: 6) {
                        ForEach(s.current.lines) { l in
                            row(l).id(l.id)
                        }
                        ForEach(s.draft.keys.sorted(),id: \.self) { key in
                            Text(ui(key) + "  " + (s.draft[key] ?? "")).foregroundStyle(sub).padding()
                        }
                        if s.current.lines.isEmpty && s.draft.isEmpty {
                            Text(s.paused ? ui("一時停止中") : s.busy ? ui("音声を待っています…") : ui("ここに発言やメモが表示されます")).foregroundStyle(sub).padding()
                        }
                        Color.clear.frame(height: 1).id("end")
                    }.padding(.horizontal,12)
                }
                .onChange(of: s.focus,initial:true) {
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
                TextField(ui("メモを追加"),text: $note).textFieldStyle(.plain).onSubmit(addNote)
                Button(action: addNote) { Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(pine) }.buttonStyle(.plain)
                    .accessibilityLabel(ui("メモを追加"))
                    .disabled(note.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }.padding(13).background(mist,in: RoundedRectangle(cornerRadius: 12)).padding(20)
        }
    }
    func addNote() {
        guard !note.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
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
                            Button(ui(k.rawValue)) { setKind(l,k) }
                        }
                        Button(ui("分類を外す")) { setKind(l,nil) }
                        Button(ui("発言を編集")) { editing = l }
                        if l.origin == nil && l.source != "メモ" {
                            Button(ui("話者を編集…")) { editingSpeaker = l }
                        }
                    } label: { Image(systemName: l.kind?.icon ?? "ellipsis").foregroundStyle(l.kind == nil ? sub : pine) }.menuStyle(.borderlessButton).fixedSize()
                }
                if l.origin != nil {
                    Button(ui("引き継ぎ元の発言を見る")) { origin = l }.buttonStyle(.link)
                }
                Text(l.text).font(.system(size: 14)).lineSpacing(5).textSelection(.enabled)
                if let original = l.recognizedText, original != l.text {
                    DisclosureGroup(ui("辞書補正前の文")) {
                        Text(original).textSelection(.enabled)
                        Button(ui("元の文に戻す")) {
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
            HStack {
                if s.tab == 1 {
                    Button(ui("要約に戻る"),systemImage:"chevron.left") { s.tab = 2 }
                    Spacer()
                    Text(ui("AIチャット")).bold()
                } else {
                    if sideBySide { Text(ui("要約")).font(.headline) }
                    Spacer()
                    Button(ui("この会議に質問する"),systemImage:"bubble.left") { s.tab = 1 }
                }
            }.padding(.horizontal,20).padding(.vertical,12)
            if s.tab != 1 {
                ScrollView {
                    VStack(alignment: .leading,spacing: 22) {
                        VStack(alignment: .leading,spacing: 10) {
                            HStack {
                                Label(ui("AI要約"),systemImage: "sparkles").bold().foregroundStyle(pine)
                                Spacer()
                                if s.aiAvailable {
                                    Picker(ui("要約の形式"),selection:Binding(get:{ s.current.summaryMode },set:s.chooseSummary)) {
                                        ForEach(SummaryTemplate.allCases.filter { $0 != .custom },id: \.self) {
                                            Text(ui($0.rawValue)).tag($0)
                                        }
                                    }.labelsHidden().fixedSize().disabled(s.summarizing).help(ui("形式を切り替えて要約を作り直す"))
                                }
                                if s.summarizing { ProgressView().controlSize(.small).help(ui("要約を更新しています")) }
                                else if s.aiAvailable { Button { s.summarize(refresh: true) } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain).help(ui("要約を更新")) }
                            }
                            if let problem = s.summaryProblem {
                                VStack(alignment: .leading, spacing: 6) {
                                    Label(problem.pauseAutomaticSummary ? ui("自動要約を一時停止中") : ui("要約を更新できませんでした"), systemImage: "info.circle").bold()
                                    Text(problem.message + ui(" 文字起こしはそのまま確認できます。"))
                                    if s.aiAvailable {
                                        Button(ui("要約をやり直す")) { s.summarize(refresh: true) }.buttonStyle(.link)
                                    }
                                }.font(.callout).fixedSize(horizontal: false, vertical: true)
                                if !s.current.summary.isEmpty { Text(ui("前回の要約")).font(.caption).foregroundStyle(sub) }
                            }
                            if let quotes = s.current.summaryQuotes, !quotes.isEmpty {
                                summarySources(quotes)
                            } else if !s.current.summary.isEmpty {
                                Text(s.current.summary).lineSpacing(5).textSelection(.enabled)
                            } else if s.summaryProblem == nil && s.current.summaryQuotes?.isEmpty == true && !s.summarizing {
                                Text(ui("これまでの発言から要点を抽出できませんでした。"))
                            } else if s.summaryProblem == nil {
                                Text(s.aiAvailable ? ui("発言6件ごとと終了時に要約します。") : ui("「設定」→「AIと自動タイトル」で利用するAIを選んでください。下の分類はキーワードによる候補です。"))
                            }
                        }.padding(16).background(pine.opacity(0.075),in: RoundedRectangle(cornerRadius: 13))
                        ForEach(Kind.allCases,id: \.self) { k in group(k) }
                        Text(ui("自動分類は候補です。発言の右上から変更できます。")).font(.caption).foregroundStyle(sub)
                    }.padding(.horizontal,20).padding(.bottom,20)
                }
            } else { chat }
        }.background(mist.opacity(0.48))
    }
    private func jumpToLine(_ id: UUID) {
        if !sideBySide { s.tab = 0 }
        if s.focus == id { s.focus = nil; Task { @MainActor in s.focus = id } }
        else { s.focus = id }
    }
    private func summarySources(_ quotes: [SummaryQuote]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(ui("発言の抜粋です。時刻を押すと原文に移動します。")).font(.caption).foregroundStyle(sub)
            ForEach(SummaryTemplate.meeting.headings.indices, id: \.self) { index in
                let rows = quotes.filter { $0.section == index }
                if !rows.isEmpty {
                    Text(SummaryTemplate.meeting.headings[index]).font(.headline)
                    ForEach(rows) { quote in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Button(stamp(quote.seconds)) { jumpToLine(quote.id) }
                                .buttonStyle(.link).font(.callout.monospacedDigit()).fixedSize()
                                .help(ui("元の発言に移動"))
                            Text(quote.text).lineSpacing(3).textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }
    @ViewBuilder func group(_ k: Kind) -> some View {
        let items = s.current.lines.filter { $0.kind == k }
        let color = k == .question ? Color.orange : (k == .task ? blue : pine)
        if k != .note || !items.isEmpty {
            VStack(alignment: .leading,spacing: 10) {
                HStack {
                    Image(systemName: k.icon).foregroundStyle(color)
                    Text(ui(k.rawValue)).font(.headline)
                    Text(String(items.count)).foregroundStyle(sub).font(.caption)
                }
                if items.isEmpty { Text(ui("まだありません")).foregroundStyle(sub).font(.callout) }
                ForEach(items) { l in
                    HStack(alignment: .top,spacing: 9) {
                        if k == .task {
                            Button {
                                s.changeLine(l.id) { $0.done.toggle() }
                            } label: { Image(systemName: l.done ? "checkmark.square.fill" : "square").font(.title3).foregroundStyle(blue) }.buttonStyle(.plain)
                        }
                        Button {
                            jumpToLine(l.id)
                        } label: {
                            VStack(alignment: .leading,spacing: 9) {
                                Text(l.text).lineSpacing(4).strikethrough(l.done && k == .task).multilineTextAlignment(.leading)
                                Label(l.label,systemImage: "arrow.up.left").font(.caption).foregroundStyle(sub)
                            }.frame(maxWidth: .infinity,alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(ui("元の発言に移動"))
                    }.padding(13).background(.white,in: RoundedRectangle(cornerRadius: 11)).overlay(RoundedRectangle(cornerRadius: 11).stroke(ink.opacity(0.08)))
                }
            }
        }
    }
    private func chatReferences(_ ids: [UUID]) -> some View {
        VStack(alignment:.leading,spacing:8) {
            ForEach(ids.indices,id: \.self) { n in
                if let line = s.current.lines.first(where:{ $0.id == ids[n] }) {
                    Button { jumpToLine(line.id) } label: {
                        VStack(alignment:.leading,spacing:3) {
                            Text("[\(n+1)]  \(line.label)").font(.caption.bold())
                            Text(line.text).foregroundStyle(ink).lineLimit(3).multilineTextAlignment(.leading)
                        }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(ui("現在の発言に移動"))
                }
            }
        }.padding(.top,6)
    }
    var chat: some View {
        let cannotAsk = !s.aiAvailable || s.aiBusy || (chatScope == .summary && s.current.summary.isEmpty)
        return VStack(alignment: .leading,spacing: 12) {
            if s.aiAvailable {
                Picker(ui("参照範囲"), selection: $chatScope) {
                    ForEach(ChatScope.allCases, id: \.self) { scope in
                        Text(ui(scope.rawValue)).tag(scope).disabled(scope == .summary && s.current.summary.isEmpty)
                    }
                }
                if chatScope == .meeting {
                    Text(ui("会議全体から関連する発言を最大6件選びます。")).font(.callout).foregroundStyle(sub)
                } else if chatScope == .question {
                    Text(ui("会議の内容を含めず、入力した質問だけで回答します。")).font(.callout).foregroundStyle(sub)
                } else if chatScope == .summary && s.current.summary.isEmpty {
                    Text(ui("要約がありません。参照範囲を変更してください。")).font(.callout).foregroundStyle(sub)
                }
            } else {
                Text(ui("「設定」→「AIと自動タイトル」で利用するAIを選んでください。")).foregroundStyle(sub)
            }
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(s.current.chat.indices,id: \.self) { i in
                            VStack(alignment:.leading,spacing:8) {
                                Text(s.current.chat[i]).textSelection(.enabled)
                                if let ids = s.current.chatSources?[i], !ids.isEmpty {
                                    DisclosureGroup(ui("参照した発言（") + String(ids.count) + ui("件）")) {
                                        chatReferences(ids)
                                    }.font(.callout).foregroundStyle(pine)
                                }
                            }.padding(12)
                                .background(s.chatFocus == i ? Color.yellow.opacity(0.18) : .white,in: RoundedRectangle(cornerRadius: 12)).id(i)
                        }
                        if s.answeringHere { ProgressView().controlSize(.small) }
                    }.frame(maxWidth: .infinity,alignment: .leading)
                }.onChange(of:s.libraryJump,initial:true) {
                    if let index = s.chatFocus { reader.scrollTo(index,anchor:.center) }
                }.onChange(of: s.current.chat.count) {
                    if s.chatFocus == nil { reader.scrollTo(s.current.chat.count-1) }
                }
            }
            if let failure = s.chatFailure {
                VStack(alignment: .leading, spacing: 6) {
                    Label(ui("回答できませんでした"), systemImage: "info.circle").bold()
                    Text(failure.reason + ui(" 質問や参照範囲を見直してください。"))
                    Button(ui("質問を編集")) {
                        question = failure.question
                        editingQuestion = true
                    }.buttonStyle(.link).disabled(!question.isEmpty)
                }.font(.callout).fixedSize(horizontal: false, vertical: true)
                    .padding(12).background(pine.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
            }
            if chatScope != .question {
                Button(ui("次に確認すべきことは？")) { s.ask(ui("次に確認すべきことは？"), scope: chatScope) }.disabled(cannotAsk)
                Button(ui("次の発言を提案")) { s.ask(ui("次の発言を一文で提案してください"), scope: chatScope) }.disabled(cannotAsk)
            }
            if question.count > 300 { Text(ui("質問は300文字以内にしてください。")).foregroundStyle(.red).font(.caption) }
            HStack {
                TextField(chatScope == .question ? ui("質問を入力") : ui("この会議について質問"),text: $question)
                    .focused($editingQuestion).onSubmit(send)
                Button(action: send) { Image(systemName: "arrow.up") }
                    .accessibilityLabel(ui("質問を送信"))
                    .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || question.count > 300)
            }.controlSize(.large).disabled(cannotAsk)
        }.padding(18)
    }
    func send() { if s.ask(question, scope: chatScope) { question = "" } }
    var settings: some View {
        VStack(alignment:.leading,spacing:16) {
            Text(file == nil ? ui("新しい会議") : ui("音声ファイルを読み込む")).font(.title2.bold())
            if let file { Label(file.lastPathComponent,systemImage:"waveform").lineLimit(1) }
            if file == nil {
                Picker(ui("音声"),selection: $s.mode) {
                    Text(ui("マイク")).tag(0)
                    Text(ui("PC音声")).tag(2)
                    Text(ui("両方")).tag(1)
                }.pickerStyle(.segmented).disabled(s.checking).onChange(of:s.mode) { s.checkMessage = "" }
                HStack {
                    Button(s.checking ? ui("確認を停止") : ui("音量を確認（15秒）")) {
                        if s.checking { s.cancelCheck(); s.checkMessage = "" }
                        else { s.checkInput() }
                    }
                    if s.checking { Meters(s:s) }
                    Text(s.checkMessage.isEmpty && !s.checking ? ui("入力音量だけを確認します") : s.checkMessage).font(.caption).foregroundStyle(sub).lineLimit(3)
                    if let access = s.checkAccess {
                        Button(ui("設定を開く")) { access.openSettings() }.buttonStyle(.link)
                    }
                }
            }
            HStack {
                Picker(ui("発話言語"),selection: $s.language) {
                    ForEach(languages.keys.sorted(),id: \.self) { key in Text(languages[key]!).tag(key) }
                }
                Spacer()
                if file == nil { Toggle(ui("字幕を表示"),isOn:$s.showCaptions).toggleStyle(.switch) }
            }
            #if WHISPER
            HStack {
                EnginePicker(s:s).fixedSize()
                Spacer()
                if file == nil {
                    Text(s.recognizer == .apple ? ui("字幕は随時更新") : ui("長い発話は途中字幕を表示"))
                        .font(.caption).foregroundStyle(sub).lineLimit(1)
                }
            }
            #endif
            DisclosureGroup(isExpanded:$details) {
                ScrollView {
                    advancedOptions.padding(.top,10).padding(.trailing,8)
                        .onGeometryChange(for:CGFloat.self, of:{ $0.size.height }) { height in
                            optionsHeight = min(205,ceil(height))
                        }
                }.frame(height:optionsHeight)
            } label: {
                HStack {
                    Text(ui("詳細設定")).bold()
                    Spacer()
                    if !details {
                        #if WHISPER
                        if s.turbo.running {
                            ProgressView().controlSize(.small)
                            Text(ui("Turboを取得・検証中…")).font(.caption)
                        } else {
                            detailsSummary
                        }
                        #else
                        detailsSummary
                        #endif
                    }
                }
            }
            Divider()
            if file == nil {
                VStack(alignment:.leading,spacing:5) {
                    Text(ui("参加者の同意を得てください。音声は保存せず、文字起こしをこのMacに保存します。"))
                    if s.mode != 0 { Text(ui("PC音声には通知音も含まれます。画面とシステムオーディオの収録権限が必要です。")) }
                    if s.showCaptions { Text(ui("画面共有に字幕が映る場合があります。")) }
                }.font(.callout).foregroundStyle(sub).fixedSize(horizontal:false,vertical:true)
            }
            HStack {
                Spacer()
                Button(ui("キャンセル")) { s.cancelCheck(); s.settingUp = false }.keyboardShortcut(.cancelAction)
                Button(ui("文字起こしを開始")) {
                    let items = s.current.carryForward(carry)
                    s.settingUp = false
                    Task { await s.endCheck(); await s.start(name, file: file, items: items) }
                }.buttonStyle(Solid()).keyboardShortcut(.defaultAction)
                #if WHISPER
                .disabled(s.turbo.running)
                #endif
            }
        }.frame(width:450).padding(24).background(.white).foregroundStyle(ink).onAppear { s.checkMessage = "" }
    }

    private var detailsSummary: some View {
        HStack(spacing:5) {
            Text(s.target.isEmpty ? ui("会議名・翻訳") : ui("翻訳") + " · " + (languages[s.target] ?? ""))
            #if WHISPER
            if !s.turbo.installed { Text("·"); Text(ui("Turboを取得")) }
            #endif
        }.foregroundStyle(sub).font(.caption)
    }

    private var advancedOptions: some View {
        VStack(alignment:.leading,spacing:14) {
            TextField(ui("会議名（任意）"),text:$name).controlSize(.large)
            if file == nil && s.automaticTitles && s.aiAvailable {
                Text(ui("空欄なら終了後にAIが会議名を付けます。")).font(.caption).foregroundStyle(sub)
            }
            Picker(ui("翻訳"),selection: $s.target) {
                Text(ui("なし")).tag("")
                ForEach(languages.keys.sorted(),id: \.self) { key in Text(languages[key]!).tag(key) }
            }
            if !s.target.isEmpty { Text(ui("翻訳には両言語のダウンロードが必要です。")).font(.caption).foregroundStyle(sub) }
            #if WHISPER
            VStack(alignment: .leading, spacing: 6) {
                if s.turbo.running {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(ui("Turboを取得・検証中…"))
                        Button(ui("中止")) { s.turbo.cancel() }
                    }
                } else if !s.turbo.installed || s.recognizer == .turbo {
                    Button(s.turbo.installed ? ui("Turboを再取得（約574 MB）") : ui("Whisper Large v3 Turboを取得（約574 MB）")) {
                        s.turbo.start { if s.settingUp { s.recognizer = .turbo } }
                    }
                    Text(ui("Hugging Faceから取得後に自動選択します。Smallより処理時間とメモリが必要です。"))
                        .font(.caption).foregroundStyle(sub).fixedSize(horizontal:false,vertical:true)
                }
                if !s.turbo.failure.isEmpty {
                    Text(s.turbo.failure).font(.caption).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)
                }
            }
            #endif
            if s.options.speakers || (s.options.enabled && !s.options.rules.isEmpty) {
                Label(ui("辞書 ") + String(s.options.enabled ? s.options.rules.count : 0) + ui(" 件  ・  話者推定 ") + (s.options.speakers ? ui("オン") : ui("オフ")),systemImage:"book.closed").foregroundStyle(pine)
            }
            if !s.current.demo && !s.current.open.isEmpty {
                Text((AppLanguage.english ? "Carry over tasks from “\(s.current.title)”" : "「\(s.current.title)」から引き継ぐ宿題")).font(.headline).lineLimit(1)
                Group {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(s.current.open) { item in
                            Toggle(item.text,isOn: Binding(get: { carry.contains(item.id) }, set: { flag in
                                if flag { carry.insert(item.id) } else { carry.remove(item.id) }
                            }))
                        }
                    }.frame(maxWidth: .infinity,alignment: .leading)
                }
            }
        }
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
                Button(ui("キャンセル")) { dismiss() }
                Button(ui("保存")) { save(line) }.disabled(line.text.isEmpty)
            }
        }.padding()
    }
}
