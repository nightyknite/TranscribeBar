import SwiftUI

struct OrganizationEditor: View {
    let store:Store
    let meeting:Meeting
    @Environment(\.dismiss) private var dismiss
    @State private var folder = ""
    @State private var tags = ""

    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Label(ui("フォルダとタグ"),systemImage:"folder").font(.title2.bold())
            Text(meeting.title).foregroundStyle(sub).lineLimit(1)
            Text(ui("フォルダ")).bold()
            HStack {
                TextField(ui("新しいフォルダ名・空欄で未分類"),text:$folder)
                Menu(ui("選択")) {
                    Button(ui("未分類")) { folder = "" }
                    ForEach(store.folders,id:\.self) { name in Button(name) { folder = name } }
                }.fixedSize()
            }
            Text(ui("タグ")).bold()
            HStack {
                TextField(ui("カンマで区切って入力"),text:$tags)
                Menu(ui("追加")) {
                    ForEach(store.allTags,id:\.self) { tag in
                        Button(tag) { tags = LibraryFilter.parseTags(tags + "," + tag).joined(separator:"、") }
                    }
                }.fixedSize().disabled(store.allTags.isEmpty)
            }
            Text(ui("この会議にだけ適用されます。次回から同じ名前を選べます。")).foregroundStyle(sub).font(.callout)
            HStack {
                Spacer()
                Button(ui("キャンセル")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(ui("保存")) {
                    store.organize(meeting.id,folder:folder,tags:tags)
                    dismiss()
                }.keyboardShortcut(.defaultAction).buttonStyle(Solid())
            }
        }.controlSize(.large).frame(width:410).padding(24)
            .onAppear { folder = meeting.folder ?? ""; tags = (meeting.tags ?? []).joined(separator:"、") }
    }
}

extension Store {
    var folders:[String] { Set(meetings.compactMap(\.folder)).sorted() }
    var allTags:[String] { Set(meetings.flatMap { $0.tags ?? [] }).sorted() }
}

struct LibraryView: View {
    let store: Store
    @Environment(\.dismiss) private var dismiss
    @State var filter = LibraryFilter()
    @State private var groups = [LibraryFilter.Group]()
    @State private var displayed:LibraryFilter?
    @State private var editing:Meeting?
    @State private var question = ""
    @State private var response = ""
    @State private var sources = [LibraryAnswer.Source]()
    @State private var requesting = false
    @State private var problem = ""
    @State private var working = true
    @State private var revision = 0
    @State private var limits = [UUID:Int]()
    @FocusState private var typing:Bool

    private struct Search:Equatable {
        var filter:LibraryFilter
        var revision:Int
    }
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Label(ui("会議ライブラリ"),systemImage:"books.vertical").font(.title2.bold())
                Spacer()
                Picker(ui("表示"),selection:$filter.page) {
                    ForEach(LibraryPage.allCases,id:\.self) { page in Text(ui(page.rawValue)).tag(page) }
                }.labelsHidden().pickerStyle(.segmented).frame(width:304).controlSize(.large)
                Spacer()
                Button(ui("閉じる")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            filters
            if filter.page == .ask { askBox }
            HStack {
                if working { ProgressView().controlSize(.small) }
                else {
                    Text((AppLanguage.english ? "\(groups.count) meetings" : "\(groups.count) 会議")).bold().foregroundStyle(pine)
                    if filter.page == .tasks { Text((AppLanguage.english ? "\(groups.reduce(0) { $0 + $1.hits.count }) tasks" : "\(groups.reduce(0) { $0 + $1.hits.count }) 件のタスク")) }
                }
                Spacer()
                switch filter.page {
                case .search: Text(ui("検索結果をクリックして元の記録へ"))
                case .tasks: Toggle(ui("完了済みも表示"),isOn:$filter.includeDone)
                case .ask: Text(ui("対象は確定した発言のみ ・ サンプルを除く"))
                }
            }.foregroundStyle(sub).font(.callout)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:10) {
                    if !store.saveFailure.isEmpty { Text(store.saveFailure).foregroundStyle(.red) }
                    if !problem.isEmpty { Text(problem).foregroundStyle(.orange).textSelection(.enabled) }
                    if filter.page == .ask && !sources.isEmpty {
                        answerCard
                    } else if groups.isEmpty && !working {
                        ContentUnavailableView(filter.page == .tasks ? ui("対象のタスクがありません") : ui("対象の会議がありません"),
                            systemImage:"magnifyingglass",description:Text(ui("キーワードや絞り込み条件を変更してみてください。")))
                            .frame(maxWidth:.infinity).padding(.top,50)
                    } else if displayed == filter {
                        ForEach(groups) { group in card(group) }
                    }
                }.padding(12)
            }.background(mist,in:RoundedRectangle(cornerRadius:14))
            if filter.page == .tasks {
                Text(ui("チェックで完了。取り消すには「完了済みも表示」をオンにします。引き継いだタスクは会議ごとに管理します。サンプルは対象外です。"))
                    .foregroundStyle(sub).font(.caption)
            }
        }.padding(22).frame(width:870,height:590).background(.white)
        .onAppear { typing = true }
        .sheet(item:$editing,onDismiss:{
            if let name = filter.folder, !name.isEmpty, !store.folders.contains(name) { filter.folder = nil }
            if let tag = filter.tag, !store.allTags.contains(tag) { filter.tag = nil }
            revision += 1
        }) { OrganizationEditor(store:store,meeting:$0) }
        .task(id:Search(filter:filter,revision:revision)) { await refresh(filter) }
        .task(id:requesting) { if requesting { await ask() } }
    }

    private var filters:some View {
        HStack(spacing:10) {
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(sub)
                TextField(filter.page == .ask ? ui("対象の会議名・発言を絞り込み") : ui("会議名・発言・話者などを検索"),text:$filter.query)
                    .textFieldStyle(.plain).focused($typing)
                if !filter.query.isEmpty {
                    Button { filter.query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain)
                }
            }.padding(10).background(mist,in:RoundedRectangle(cornerRadius:9))
            Picker(ui("フォルダ"),selection:$filter.folder) {
                Text(ui("すべてのフォルダ")).tag(String?.none)
                Text(ui("未分類")).tag(Optional(""))
                ForEach(store.folders,id:\.self) { Text($0).tag(Optional($0)) }
            }.labelsHidden().frame(width:165)
            Picker(ui("タグ"),selection:$filter.tag) {
                Text(ui("すべてのタグ")).tag(String?.none)
                ForEach(store.allTags,id:\.self) { Text("#" + $0).tag(Optional($0)) }
            }.labelsHidden().frame(width:145)
            Button(ui("リセット")) { filter = LibraryFilter(page:filter.page) }
        }.controlSize(.large)
    }

    private func card(_ group:LibraryFilter.Group) -> some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:10) {
                Button { open(group.id) } label: {
                    Text(group.title.isEmpty ? ui("無題の会議") : group.title).font(.headline).lineLimit(1)
                }.buttonStyle(.plain)
                Text(group.date.formatted()).font(.caption).foregroundStyle(sub)
                Spacer()
                if !group.detail.isEmpty { Text(group.detail).foregroundStyle(pine).font(.callout).lineLimit(1) }
                if filter.page == .ask {
                    Text((AppLanguage.english ? "\(group.hits.count) entries" : "\(group.hits.count) 発言")).foregroundStyle(sub)
                } else {
                    Button { editing = store.meetings.first { $0.id == group.id } } label: {
                        Image(systemName:"folder.badge.plus").foregroundStyle(pine)
                    }.buttonStyle(.plain).help(ui("フォルダとタグを編集"))
                }
            }
            if filter.page != .ask {
                let count = limits[group.id] ?? 4
                ForEach(group.hits.prefix(count)) { hit in
                    Divider()
                    HStack(alignment:.top,spacing:10) {
                        if filter.page == .tasks, let line = hit.line, line.kind == .task {
                            Button {
                                store.changeLine(line.id,in:group.id) { $0.done.toggle() }
                                revision += 1
                            } label: {
                                Image(systemName:line.done ? "checkmark.square.fill" : "square").font(.title3).foregroundStyle(pine)
                            }.buttonStyle(.plain).help(line.done ? ui("未完了に戻す") : ui("完了にする"))
                        }
                        Button { open(group.id,hit) } label: {
                            VStack(alignment:.leading,spacing:5) {
                                Text(hit.label).font(.caption).foregroundStyle(sub).lineLimit(1)
                                snippet(hit.text).lineLimit(3).lineSpacing(3)
                                    .strikethrough(filter.page == .tasks && hit.line?.done == true)
                            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                if group.hits.count > 4 {
                    HStack {
                        if count < group.hits.count {
                            Button((AppLanguage.english ? "Show \(min(group.hits.count-count,20)) more" : "さらに\(min(group.hits.count-count,20))件を表示")) { limits[group.id] = count + 20 }
                        }
                        if count > 4 { Button(ui("折りたたむ")) { limits[group.id] = nil } }
                        Spacer()
                        Text((AppLanguage.english ? "\(group.hits.count) total" : "全\(group.hits.count)件")).font(.caption).foregroundStyle(sub)
                    }.buttonStyle(.link)
                }
            }
        }.padding(14).background(.white,in:RoundedRectangle(cornerRadius:10))
    }

    private func snippet(_ text:String) -> Text {
        let ranges = filter.terms.compactMap { text.range(of:$0,options:[.caseInsensitive,.widthInsensitive]) }
        guard let match = ranges.min(by:{ $0.lowerBound < $1.lowerBound }) else { return Text(text.prefix(220)) }
        let start = text.index(match.lowerBound,offsetBy:-28,limitedBy:text.startIndex) ?? text.startIndex
        let before = (start == text.startIndex ? "" : "…") + String(text[start..<match.lowerBound])
        return Text("\(before)\(Text(text[match]).bold().foregroundStyle(pine))\(text[match.upperBound...].prefix(160))")
    }

    private func open(_ id:UUID,_ hit:LibraryFilter.Hit? = nil) {
        guard !store.busy else { return }
        store.openResult(id,hit:hit)
        dismiss()
    }

    private func refresh(_ request:LibraryFilter) async {
        requesting = false
        sources = []
        response = ""
        problem = ""
        working = true
        if request != displayed { groups = []; limits = [:] }
        do {
            if !request.query.isEmpty { try await Task.sleep(for:.milliseconds(150)) }
            let records = store.meetings
            let job = Task.detached(priority:.userInitiated) { try request.results(records) }
            let output = try await withTaskCancellationHandler { try await job.value } onCancel:{ job.cancel() }
            try Task.checkCancellation()
            groups = output
            displayed = request
            working = false
        } catch { if !Task.isCancelled { working = false; problem = error.localizedDescription } }
    }

    private var askBox:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                TextField(ui("例：前回から公開予定日はどう変わった？"),text:$question)
                    .textFieldStyle(.roundedBorder).disabled(requesting)
                    .onSubmit { if canAsk { requesting = true } }
                    .onChange(of:question) { sources = []; response = ""; problem = "" }
                if requesting {
                    ProgressView().controlSize(.small)
                    Button(ui("中止")) { requesting = false; sources = [] }
                } else {
                    Button(ui("質問する")) { requesting = true }.buttonStyle(Solid()).disabled(!canAsk).opacity(canAsk ? 1 : 0.45)
                }
            }.controlSize(.large)
            Text(!store.aiAvailable ? ui("「設定」→「AIと自動タイトル」で利用するAIを選んでください。") :
                    question.count > 300 ? ui("質問は300文字以内にしてください。") :
                    ui("対象から最大8件の発言を抜粋してMac上で回答します。発言と照合してください。質問と回答は保存しません。"))
                .foregroundStyle(sub).font(.callout)
        }
    }
    private var canAsk:Bool {
        store.aiAvailable && !working && !groups.isEmpty && question.count <= 300 &&
            !question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }
    private var answerCard:some View {
        VStack(alignment:.leading,spacing:10) {
            if !response.isEmpty {
                Label(ui("回答"),systemImage:"sparkles").foregroundStyle(pine).bold()
                Text(response.replacingOccurrences(of:"**",with:"")).lineSpacing(5).textSelection(.enabled)
                Divider()
            }
            Text(ui("参照した発言")).bold()
            ForEach(sources) { item in
                Button { open(item.hit.meeting,item.hit) } label: {
                    VStack(alignment:.leading,spacing:4) {
                        Text((AppLanguage.english ? "[\(item.id)]  \(item.title)  ·  \(item.date.formatted())  ·  \(item.hit.label)" : "[\(item.id)]  \(item.title)  ・  \(item.date.formatted())  ・  \(item.hit.label)")).foregroundStyle(pine).font(.callout)
                        Text(item.excerpt).lineSpacing(3)
                    }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(16).background(.white,in:RoundedRectangle(cornerRadius:10))
    }
    private func ask() async {
        let prompt = question
        problem = ""
        response = ""
        do {
            let job = Task.detached(priority:.userInitiated) { [groups] in
                try LibraryAnswer.sources(groups,question:prompt)
            }
            let records = try await withTaskCancellationHandler { try await job.value } onCancel:{ job.cancel() }
            try Task.checkCancellation()
            sources = records
            let result = try await LibraryAnswer.answer(prompt,sources:records,ollama:store.ai.ollama)
            try Task.checkCancellation()
            response = result
        } catch {
            if Task.isCancelled { return }
            problem = ui("回答できませんでした。") + AIProblem.describe(error).message + (sources.isEmpty ? "" : ui(" 発言の抜粋を確認してください。"))
        }
        requesting = false
    }
}
