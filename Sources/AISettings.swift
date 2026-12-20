import SwiftUI

struct AISettings: View {
    let store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var useOllama: Bool
    @State private var automaticTitles: Bool
    @State private var model: String
    @State private var models: [String] = []
    @State private var problem = ""
    @State private var loading = false
    @State private var revision = 0
    @State private var operation = Operation.connect
    @State private var connected = false
    @State private var progress: Double?
    private let runtime = OllamaRuntime.shared

    private enum Operation { case connect, install, pull }

    private func run(_ next: Operation) {
        operation = next
        revision += 1
    }

    init(store: Store) {
        self.store = store
        _automaticTitles = State(initialValue:store.automaticTitles)
        _useOllama = State(initialValue:store.ai.ollama != nil)
        _model = State(initialValue:store.ai.ollama?.model ?? "")
    }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Label(ui("AI設定"), systemImage:"sparkles").font(.title2.bold()).foregroundStyle(pine)
            Text(ui("議事録、AIチャット、横断AI、会議名の生成に使うモデルを選びます。"))
            Picker(ui("使用するAI"),selection:$useOllama) {
                Text("Apple Intelligence").tag(false)
                Text("Ollama").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
                .disabled(useOllama && loading && operation != .connect)
                .onChange(of:useOllama) { run(.connect) }
            if useOllama {
                HStack {
                    Label(connected ? ui("ローカル接続済み") : Ollama.address,
                          systemImage:connected ? "checkmark.circle" : "desktopcomputer")
                        .font(.callout).foregroundStyle(connected ? pine : sub)
                    Spacer()
                    Button(ui("再接続"),systemImage:"arrow.clockwise") { run(.connect) }.disabled(loading)
                }
                if loading {
                    let message = operation == .pull ? ui("Qwen3 4Bを取得中") :
                        operation == .install ? ui("Ollamaを準備中") : ui("Ollamaに接続中")
                    if let progress { ProgressView(message,value:progress) }
                    else { ProgressView(message).controlSize(.small) }
                }
                if !problem.isEmpty {
                    Label(problem,systemImage:"exclamationmark.triangle").fixedSize(horizontal:false,vertical:true)
                        .foregroundStyle(.orange)
                }
                if !models.isEmpty {
                    Picker(ui("ローカルモデル"),selection:$model) {
                        if !models.contains(model) { Text(ui("モデルを選択")).tag(model) }
                        ForEach(models,id:\.self) { Text($0).tag($0) }
                    }
                }
                if !loading && connected && !models.contains(Ollama.recommended) {
                    Button(ui("Qwen3 4Bを取得（約2.5 GB）"),systemImage:"arrow.down.circle") { run(.pull) }
                } else if !loading && !connected && runtime.needsInstall {
                    Button(ui("Ollamaを準備（約200 MB）"),systemImage:"arrow.down.circle") { run(.install) }
                }
                Text(ui("会議のテキストをこのMac上のOllamaに渡します。クラウド無効を確認できない場合は処理を停止します。"))
            } else {
                Label(MeetingAI().available() ? ui("このMacで利用できます") : ui("システム設定で Apple Intelligence を有効にしてください。"),
                      systemImage:"desktopcomputer").foregroundStyle(sub)
            }
            Toggle(ui("会議名が空欄なら収録終了後に自動で付ける"),isOn:$automaticTitles)
            Divider()
            HStack {
                Spacer()
                Button(ui("キャンセル")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(ui("保存")) {
                    store.automaticTitles = automaticTitles
                    store.setAI(model:useOllama ? model : nil)
                    dismiss()
                }.buttonStyle(Solid()).keyboardShortcut(.defaultAction)
                    .disabled(store.aiBusy || (useOllama && (loading || !models.contains(model))))
            }
        }.padding(24).frame(width:500).fixedSize(horizontal:false,vertical:true)
        .task(id:useOllama ? revision : -1) {
            guard useOllama else { return }
            await refresh()
        }
    }

    private func refresh() async {
        loading = true
        problem = ""
        progress = nil
        defer {
            if !Task.isCancelled { loading = false }
        }
        do {
            if operation == .install { try await runtime.install() }
            if operation == .pull {
                try await Ollama.pullRecommended { progress = $0 }
            }
            let list = try await runtime.models()
            try Task.checkCancellation()
            connected = true
            models = list
            if operation == .pull && list.contains(Ollama.recommended) { model = Ollama.recommended }
            else if !list.contains(model) { model = list.contains(Ollama.recommended) ? Ollama.recommended : list.first ?? "" }
        } catch {
            guard !Task.isCancelled else { return }
            if operation != .pull {
                connected = false
                models = []
            }
            problem = AIProblem.describe(error).message
        }
    }
}
