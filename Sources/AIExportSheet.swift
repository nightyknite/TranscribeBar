import SwiftUI
import UniformTypeIdentifiers

// Read-only AppKit preview keeps large JSONL files selectable without creating a view per record.
private struct ExportPreview: NSViewRepresentable {
    let content:String
    func makeNSView(context:Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.isRichText = false
        text.isSelectable = true
        text.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        text.textContainerInset = NSSize(width:10,height:12)
        text.textColor = .labelColor
        text.backgroundColor = .textBackgroundColor
        text.setAccessibilityLabel(ui("AI用ファイルのプレビュー"))
        return scroll
    }
    func updateNSView(_ view:NSScrollView,context:Context) {
        guard let text = view.documentView as? NSTextView, text.string != content else { return }
        text.string = content
        text.scrollToBeginningOfDocument(nil)
    }
}

struct AIExportSheet: View {
    let meeting: Meeting
    @Environment(\.dismiss) var dismiss
    @State private var options: AIOptions
    @State private var ready: AIOptions?
    @State private var preview: AIExport?
    @State private var message = ""
    @State private var problem = ""
    @AppStorage("savedAIRequest") private var saved = ""

    init(meeting:Meeting) {
        self.meeting = meeting
        _options = State(initialValue:AIOptions(template:meeting.summaryMode))
    }
    private var document: AIExport? { ready == options ? preview : nil }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Label(ui("外部AI用に書き出す"),systemImage:"doc.text.magnifyingglass").font(.title2.bold())
                Spacer()
                Label(ui("このMacで作成・自動送信なし"),systemImage:"lock.fill").foregroundStyle(pine)
            }
            Text(ui("この画面を開いた時点の確定済み発言を使います。メモ・翻訳・チャット・既存の要約は含みません。"))
                .font(.callout).foregroundStyle(sub)
            HStack(alignment:.top,spacing:18) {
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        Text(ui("要約テンプレート")).bold()
                        Picker(ui("用途"),selection:$options.template) {
                            ForEach(SummaryTemplate.allCases,id:\.self) { mode in Text(ui(mode.rawValue)).tag(mode) }
                        }.labelsHidden().frame(maxWidth:.infinity).controlSize(.large)
                        if options.template == .custom {
                            Text(ui("依頼文")).font(.callout)
                            editor($options.custom,height:90)
                            HStack {
                                Button(ui("このMacに記憶")) { saved = options.custom; message = ui("依頼文を記憶しました") }
                                    .disabled(options.custom.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                                    .help(ui("マスキング前の依頼文を次回用に保存します"))
                                if !saved.isEmpty { Button(ui("記憶を消去")) { saved = ""; message = ui("記憶を消去しました") } }
                            }.controlSize(.small)
                        } else {
                            Text(options.template.instruction).foregroundStyle(sub).font(.callout).fixedSize(horizontal:false,vertical:true)
                        }
                        Divider()
                        Toggle(ui("個人情報をマスク"),isOn:$options.mask).toggleStyle(.switch).tint(pine).bold()
                        if options.mask {
                            Text(ui("話者名、メール、電話番号、郵便番号、URLを仮名に置換します。")).font(.callout).foregroundStyle(sub)
                            Text(ui("追加で隠す語句")).bold()
                            Text(ui("会社名や人名などを1行に1つ入力")).font(.caption).foregroundStyle(sub)
                            editor($options.terms,height:74)
                        }
                        Label(options.mask ? ui("検出漏れがあります。住所や人名をプレビューで確認してください。") : ui("マスクはオフです。発言と話者名がそのまま出力されます。"),
                              systemImage:"exclamationmark.triangle").font(.callout)
                            .foregroundStyle(Color(red:0.55,green:0.31,blue:0.04)).fixedSize(horizontal:false,vertical:true)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(14)
                }.frame(width:290).background(mist,in:RoundedRectangle(cornerRadius:12))
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Text(ui("プレビュー")).bold()
                        Spacer()
                        if let doc = document {
                            Text((AppLanguage.english ? "\(doc.count) entries · \(doc.replacements) replacements" : "\(doc.count)件の発言  ·  \(doc.replacements)か所を置換")).foregroundStyle(sub).font(.callout)
                        }
                    }
                    Group {
                        if let doc = document { ExportPreview(content:doc.content) }
                        else if !problem.isEmpty { Text(problem).foregroundStyle(sub) }
                        else { ProgressView(ui("作成中…")) }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                        .background(.white).clipShape(RoundedRectangle(cornerRadius:10))
                        .overlay(RoundedRectangle(cornerRadius:10).stroke(ink.opacity(0.15)))
                }
            }
            HStack {
                Button(ui("閉じる")) { dismiss() }.keyboardShortcut(.cancelAction)
                Text(message).font(.callout).foregroundStyle(pine).lineLimit(2)
                Spacer()
                Button(ui("Markdownで保存…"),systemImage:"square.and.arrow.down") { save() }
                    .controlSize(.large).disabled(document == nil)
                Button(ui("コピー"),systemImage:"doc.on.doc") { copy() }.buttonStyle(Solid())
                    .disabled(document == nil).opacity(document == nil ? 0.45 : 1)
            }
        }.padding(22).frame(width:880,height:600)
        .onAppear { options.custom = saved }
        .task(id:options) { await render(options) }
    }

    private func editor(_ text:Binding<String>,height:CGFloat) -> some View {
        TextEditor(text:text).font(.body).frame(height:height).padding(5)
            .background(.white,in:RoundedRectangle(cornerRadius:7))
            .overlay(RoundedRectangle(cornerRadius:7).stroke(ink.opacity(0.15)))
    }
    private func render(_ request:AIOptions) async {
        ready = nil
        preview = nil
        problem = ""
        message = ""
        do {
            try await Task.sleep(for:.milliseconds(140))
            let job = Task.detached(priority:.userInitiated) { [meeting] in try meeting.aiExport(request) }
            let doc = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            try Task.checkCancellation()
            preview = doc
            ready = request
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
    private func copy() {
        guard let document else { return }
        let board = NSPasteboard.general
        board.clearContents()
        message = board.setString(document.content,forType:.string) ? ui("コピーしました") : ui("コピーできませんでした")
    }
    private func save() {
        guard let document else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = document.filename
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try document.content.write(to:url,atomically:true,encoding:.utf8)
            message = ui("保存しました")
        } catch { message = error.localizedDescription }
    }
}
