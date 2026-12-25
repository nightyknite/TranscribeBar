import SwiftUI

struct Correction: Codable, Identifiable, Equatable {
    var id = UUID()
    var from = ""
    var to = ""
}

// A single left-to-right pass prevents replacements from feeding into one another.
struct Glossary {
    private let pattern: NSRegularExpression?
    private let values: [String:String]
    static func key(_ s:String) -> String { s.precomposedStringWithCanonicalMapping.lowercased() }
    private let englishTerms: Bool
    let whisperPrompt: String

    // Keep the prompt short. Long lists can bias unrelated Japanese speech.
    private static func prompt(_ rules:[Correction]) -> String {
        var words = [String]()
        var seen = Set<String>()
        for rule in rules {
            let word = rule.to.trimmingCharacters(in:.whitespaces)
            guard (2...32).contains(word.utf8.count),
                  word.range(of: #"\A[A-Za-z0-9][A-Za-z0-9.+#-]*( [A-Za-z0-9][A-Za-z0-9.+#-]*){0,2}\z"#,options:.regularExpression) != nil,
                  word.contains(where: { $0.isLetter }),
                  seen.insert(key(word)).inserted else { continue }
            words.append(word)
            if words.count == 4 { break }
        }
        return words.joined(separator:", ")
    }
    // Spaces mark optional breaks between tokens in the recognizer's output.
    private static let terms: [(name:String, variants:[String])] = [
        ("Zoom", ["ズーム"]), ("Slack", ["スラック"]), ("GitHub", ["Git Hub", "ギット ハブ"]),
        ("ChatGPT", ["Chat G P T", "チャット G P T", "チャット ジーピーティー"]),
        ("OpenAI", ["Open AI", "オープン AI", "オープン エーアイ"]),
        ("Google Meet", ["Google ミート", "グーグル ミート", "グーグル Meet"]),
        ("Microsoft Teams", ["Microsoft チームズ", "マイクロソフト チームズ", "マイクロソフト Teams"]),
        ("Visual Studio Code", ["ビジュアル スタジオ コード"]),
        ("Notion", ["ノーション"]), ("Figma", ["フィグマ"]),
        ("Google Drive", ["Google ドライブ", "グーグル ドライブ", "グーグル Drive"]),
        ("JavaScript", ["Java Script", "ジャバ スクリプト"]),
        ("TypeScript", ["Type Script", "タイプ スクリプト"]),
        ("PDF", ["P D F", "ピー ディー エフ"]),
        ("Docker", ["ドッカー"]), ("Python", ["パイソン"]),
        ("API", ["A P I", "エー ピー アイ"]), ("AWS", ["A W S", "エー ダブリュー エス"]),
        ("S3", ["エス スリー"]), ("CSV", ["C S V", "シー エス ブイ"])
    ]
    // Only resolve ambiguous kana and numbers when the following phrase
    // supplies context. Leave identifiers, version numbers and counts alone.
    private static let contextualTerms: [(name:String, pattern:String)] = [
        ("Notionに", #"(?<![ァ-ヺーA-Za-z0-9_])ノーション2\h+(?=(?:議事録|技術録|メモ|資料|記録)を(?:残|保存|書|追加|共有|記録))"#),
        ("Figma", #"(?<![ァ-ヺーA-Za-z0-9_])フィグま(?=で\h*(?:デザイン|画面設計|ワイヤーフレーム|プロトタイプ|UI設計))"#)
    ]
    private static let termNames = contextualTerms.map(\.name) + terms.map(\.name)
    private static let termPattern: NSRegularExpression = {
        let groups = terms.map { term in
            let alternatives = (term.variants + [term.name]).map { variant in
                let word = variant.split(separator:" ").map { NSRegularExpression.escapedPattern(for:String($0)) }
                    .joined(separator:#"\h*"#)
                let left = variant.first!.isASCII ? "[a-z0-9_]" : "[ァ-ヺー]"
                let right = variant.last!.isASCII ? "[a-z0-9_]" : "[ァ-ヺー]"
                return "(?<!\(left))\(word)(?!\(right))"
            }
            return "(" + alternatives.joined(separator:"|") + ")"
        }
        let contextual = contextualTerms.map { "(" + $0.pattern + ")" }
        return try! NSRegularExpression(pattern:(contextual + groups).joined(separator:"|"),options:.caseInsensitive)
    }()
    init(_ rules: [Correction] = [], englishTerms:Bool = false) {
        self.englishTerms = englishTerms
        whisperPrompt = englishTerms ? Self.prompt(rules) : ""
        var replacements = [String:String]()
        let expressions = rules.sorted { $0.from.count > $1.from.count }.compactMap { rule -> String? in
            guard !rule.from.isEmpty, !rule.to.isEmpty else { return nil }
            replacements[Self.key(rule.from)] = rule.to
            let chars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
            let left = chars.contains(rule.from.first!) ? "(?<![a-zA-Z0-9])" : ""
            let right = chars.contains(rule.from.last!) ? "(?![a-zA-Z0-9])" : ""
            return left + NSRegularExpression.escapedPattern(for:rule.from.precomposedStringWithCanonicalMapping) + right
        }
        pattern = expressions.isEmpty ? nil : try? NSRegularExpression(pattern:expressions.joined(separator:"|"),options:.caseInsensitive)
        values = replacements
    }
    // Only fold full-width ASCII in the built-in matcher. Each replacement
    // occupies one UTF-16 unit, so ranges still refer to the original text.
    private static func matchingText(_ input:String) -> String {
        guard input.unicodeScalars.contains(where:{ (0xFF01...0xFF5E).contains($0.value) }) else { return input }
        var folded = String.UnicodeScalarView()
        for scalar in input.unicodeScalars {
            let value = scalar.value
            folded.append((0xFF01...0xFF5E).contains(value) ? UnicodeScalar(value - 0xFEE0)! : scalar)
        }
        return String(folded)
    }

    func apply(_ raw:String) -> String {
        guard pattern != nil || englishTerms else { return raw }
        let input = raw.precomposedStringWithCanonicalMapping
        let matching = englishTerms ? Self.matchingText(input) : input
        let text = input as NSString
        let output = NSMutableString(string:input)
        let range = NSRange(location:0,length:text.length)
        let custom = pattern?.matches(in:input,range:range) ?? []
        // Process gaps from right to left so custom entries always win, even inside a product name.
        func correctGap(_ start:Int, _ end:Int) {
            guard englishTerms, start < end else { return }
            let gap = NSRange(location:start,length:end-start)
            for match in Self.termPattern.matches(in:matching,options:.withTransparentBounds,range:gap).reversed() {
                if let index = Self.termNames.indices.first(where:{ match.range(at:$0+1).location != NSNotFound }) {
                    output.replaceCharacters(in:match.range,with:Self.termNames[index])
                }
            }
        }
        var end = text.length
        for match in custom.reversed() {
            correctGap(NSMaxRange(match.range),end)
            end = match.range.location
            if let replacement = values[Self.key(text.substring(with:match.range))] {
                output.replaceCharacters(in:match.range,with:replacement)
            }
        }
        correctGap(0,end)
        return output as String
    }
}

@MainActor @Observable final class RecognitionOptions {
    private let defaults:UserDefaults
    var rules:[Correction]
    var enabled:Bool
    var englishTerms:Bool
    func glossary(for language:String) -> Glossary {
        Glossary(enabled ? rules : [],englishTerms:englishTerms && language == "ja-JP")
    }
    var speakers:Bool
    init(_ defaults:UserDefaults = .standard) {
        self.defaults = defaults
        rules = defaults.data(forKey:"corrections").flatMap { try? JSONDecoder().decode([Correction].self,from:$0) } ?? []
        enabled = defaults.object(forKey:"correctSpelling") as? Bool ?? true
        englishTerms = defaults.bool(forKey:"englishTerms")
        speakers = defaults.bool(forKey:"groupSpeakers")
    }
    func save(_ rules:[Correction],enabled:Bool,speakers:Bool,englishTerms:Bool) {
        self.rules = rules
        self.enabled = enabled
        self.englishTerms = englishTerms
        defaults.set(englishTerms,forKey:"englishTerms")
        self.speakers = speakers
        defaults.set(try? JSONEncoder().encode(rules),forKey:"corrections")
        defaults.set(enabled,forKey:"correctSpelling")
        defaults.set(speakers,forKey:"groupSpeakers")
    }
}

struct RecognitionSettings: View {
    let options: RecognitionOptions
    @Environment(\.dismiss) var dismiss
    @State private var rules: [Correction] = []
    @State private var enabled = true
    @State private var englishTerms = false
    @State private var speakers = false
    @State private var installed = FileManager.default.fileExists(atPath:SpeakerModel.location.path)
    @State private var downloading: Task<Void,Never>?
    @State private var failure = ""
    @State private var sample = ""
    private var entries:[Correction] {
        rules.map { Correction(id:$0.id,from:$0.from.trimmingCharacters(in:.whitespacesAndNewlines),
                               to:$0.to.trimmingCharacters(in:.whitespacesAndNewlines)) }
             .filter { !$0.from.isEmpty || !$0.to.isEmpty }
    }
    private var invalid:String? {
        if entries.contains(where:{ $0.from.isEmpty || $0.to.isEmpty }) { return ui("誤表記と正しい表記の両方を入力してください。") }
        if Set(entries.map { Glossary.key($0.from) }).count != entries.count { return ui("同じ誤表記が複数あります。") }
        return nil
    }
    var body: some View {
        VStack(alignment:.leading,spacing:15) {
            Text(ui("辞書と話者")).font(.title.bold())
            Toggle(ui("ユーザー辞書で表記を補正する"),isOn:$enabled).font(.headline)
            Text(ui("次の収録・読み込みから有効です。日本語で英字補正もオンにすると、Whisperは辞書の英字表記を先頭から最大4件、認識時に参照します。")).foregroundStyle(sub)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing:8) {
                        ForEach($rules) { $rule in
                            HStack {
                                TextField(ui("誤表記（例：トランスクライブバー）"),text:$rule.from)
                                Image(systemName:"arrow.right")
                                TextField(ui("正しい表記（例：TranscribeBar）"),text:$rule.to)
                                Button { let id = rule.id; rules.removeAll { $0.id == id } } label: { Image(systemName:"minus.circle") }
                                    .buttonStyle(.plain).accessibilityLabel(ui("項目を削除"))
                            }.id(rule.id)
                        }
                    }.padding(2)
                }.frame(height:118)
                HStack {
                    Button(ui("項目を追加"),systemImage:"plus") { rules.append(Correction()) }.disabled(rules.count >= 100)
                    Spacer()
                    if let invalid { Text(invalid).foregroundStyle(.red) }
                    Text("\(entries.count) / 100").foregroundStyle(sub)
                }.onChange(of:rules.count) { old,new in
                    if new > old, let id = rules.last?.id { reader.scrollTo(id) }
                }
            }
            Toggle(ui("日本語の製品名・略語を英字に補正する（スラック → Slack など）"),isOn:$englishTerms)
            TextField(ui("試しに文章を入力"),text:$sample)
            if !sample.isEmpty { Text(Glossary(enabled ? entries : [],englishTerms:englishTerms).apply(sample)).foregroundStyle(pine).lineLimit(2) }
            Divider()
            Toggle(ui("話者を自動で推定する（ベータ）"),isOn:$speakers).font(.headline).disabled(!installed || downloading != nil)
            Text(ui("同じ入力内の声を発言ごとに分類します。音声と声の特徴は端末内で処理し、ファイルには保存しません。短い発言や同時発話では誤判定があります。")).foregroundStyle(sub).fixedSize(horizontal:false,vertical:true)
            HStack {
                if downloading != nil { ProgressView().controlSize(.small); Text(ui("ダウンロード中…")) }
                else {
                    Button(installed ? ui("再ダウンロード") : ui("モデルを取得（約26 MB）")) {
                        failure = ""
                        downloading = Task {
                            defer { downloading = nil }
                            do { try await SpeakerModel.install(); installed = true; speakers = true }
                            catch { if !Task.isCancelled { failure = error.localizedDescription } }
                        }
                    }
                    Link("Hugging Face · ReDimNet2-B6",destination:URL(string:"https://huggingface.co/Yehor/ReDimNet2-B6-CoreML")!)
                }
            }
            if !failure.isEmpty { Text(failure).foregroundStyle(.red).lineLimit(2) }
            HStack {
                Spacer()
                Button(ui("キャンセル")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(ui("保存")) {
                    options.save(entries,enabled:enabled,speakers:speakers,englishTerms:englishTerms)
                    dismiss()
                }.buttonStyle(Solid()).disabled(invalid != nil || downloading != nil)
            }
        }.padding(26).frame(width:620)
        .onAppear {
            rules = options.rules.isEmpty ? [Correction()] : options.rules
            englishTerms = options.englishTerms
            enabled = options.enabled
            speakers = installed && options.speakers
        }.onDisappear { downloading?.cancel() }
    }
}

struct SpeakerEditor: View {
    let store: Store
    let line: Line
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var group = false
    @State private var includeIndividual = false
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text(ui("話者を編集")).font(.title2.bold())
            Text(line.label).foregroundStyle(sub)
            Text(line.text).lineLimit(3)
            TextField(ui("名前を入力（空欄で解除）"),text:$name).controlSize(.large)
            if let voice = line.voiceID {
                Toggle(ui("この会議で「") + AppLanguage.voiceLabel(voice) + ui("」と推定した発言にまとめて適用"),isOn:$group)
                if group {
                    let matching = store.current.lines.filter { $0.sameVoice(as:line) }
                    let protected = matching.filter { $0.id != line.id && $0.protectedSpeaker }.count
                    let count = matching.count - (includeIndividual ? 0 : protected)
                    if protected > 0 {
                        Toggle(ui("個別に付けた名前も上書きする"),isOn:$includeIndividual)
                    }
                    Text(AppLanguage.english ? "Applies to \(count) utterances from \(AppLanguage.source(line.source))" : "\(line.source)の発言\(count)件に適用")
                        .font(.caption).foregroundStyle(sub)
                }
            }
            HStack {
                Spacer()
                Button(ui("キャンセル")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(ui("保存")) {
                    store.setSpeaker(line,name:name,group:group,includeIndividual:includeIndividual)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(name.count > 40)
            }
        }.frame(width:410).padding(24).onAppear { name = line.speaker ?? "" }
    }
}
