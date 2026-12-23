import Foundation

enum Kind: String, CaseIterable, Codable {
    case decision = "決定事項", task = "アクション", question = "未解決", note = "メモ"
    var icon: String {
        switch self {
        case .decision: "checkmark.seal.fill"
        case .task: "checklist"
        case .question: "questionmark.circle.fill"
        case .note: "bookmark.fill"
        }
    }
    static func sentences(_ text: String) -> [String] {
        var result = [String]()
        var part = ""
        for char in text {
            part.append(char)
            if "。！？!?".contains(char) {
                result.append(part.trimmingCharacters(in: .whitespacesAndNewlines))
                part = ""
            }
        }
        let last = part.trimmingCharacters(in: .whitespacesAndNewlines)
        if !last.isEmpty { result.append(last) }
        return result
    }
    static func explicitDecision(_ text: String) -> Bool {
        let t = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isUncertain(t), !t.contains("不合意"), !t.contains("不決定"),
              t.range(of: #"\b(?:we|the team) (?:have |has )?(?:agreed|decided) (?:to|on) (?:possibly|consider|explore|evaluate|discuss whether|look into)\b"#,options:.regularExpression) == nil else { return false }
        return t.range(of: #"(決定|確定|合意)(しました|します|した|です|となりました|となった)?[。！!\.\s]*$|決まりました[。！!\s]*$|^(we|the team) (have |has )?(agreed to|agreed on|decided to|decided on) "#, options:.regularExpression) != nil
    }
    static func conditionalChange(_ t: String) -> Bool {
        if t.range(of: #"(?:承認|許可|合意|確認|決裁)(?:が|を)?(?:下り|おり|取れ|得られ|でき|通っ|され|し|出)(?:れば|たら|次第)|(?:承認|許可|決裁)が(?:下りる|おりる|出る)ことを条件に|(?:通れば|認められれば|次第で)"#,options:.regularExpression) != nil { return true }
        return t.range(of: #"\b(?:if|once|when|after) (?:we get approval|approved|confirmed|authorized|approval is granted)\b|\bconditional on\b"#,options:.regularExpression) != nil
    }
    static func isUncertain(_ t: String) -> Bool {
        // A deadline for making a decision is not a decision on the outcome.
        if conditionalChange(t) || t.range(of: #"までに[^。！？]*?(?:決定|確定|合意)(?:します|する)[。！!\s]*$|\b(?:proposed|unconfirmed|tentatively|assuming)\b"#,options:.regularExpression) != nil { return true }
        return ["仮で","仮の","仮案","ほぼ確定","ほぼ決定","内定段階","承認待ち","調整中","?","？","未定","未確定","未決","まだ","未合意","ない","ません","保留","見送り","撤回","取り消",
                "予定","提案","検討","候補","ましょう","かもしれ","場合","なら","仮に","でしたら","したら","されたら","できたら","であれば",
                "要確認","仮決定","仮合意","暫定","仮確定","不確定","未承認","条件付き",
                "取消","白紙","一旦","いったん"," not ","never ","pending","tentative",
                "却下","取り下げ","キャンセル","中止案","見直し中","未成立","合意せず",
                "provisional","probably","possibly","might ","may be ","on hold","postponed","withdrawn"," if ","unless ","subject to ","provided that ","cancelled","canceled"].contains(where:t.contains)
            || t.range(of: #"^(?:we|the team) .*\b(but|however|depending on)\b"#,options:.regularExpression) != nil
    }
    // Apply the same exclusions to model-selected follow-ups and task badges.
    static func excludesAction(_ text: String) -> Bool {
        let t = text.lowercased().replacingOccurrences(of:"’",with:"'")
        if t.range(of:#"^(どうぞ|引き続き|本日も)?よろしくお願い(いた)?します[。！!\s]*$"#,options:.regularExpression) != nil { return true }
        if t.range(of:#"^(?:it|there|this|that) will\b|^(?:ok|okay|thanks|thank you|はい|了解しました|承知しました|ありがとうございます)[。.!！\s]*$"#,options:.regularExpression) != nil { return true }
        if ["しません","できません","しない","できない","ませんでした","見送ります","取りやめ","提案です","検討しましょう","済ませました","不要","見送り","中止","中断","撤回","却下","取り消","取消","取り下げ",
            "保留","仮に","場合","ならば","できたら","されたら","であれば","かもしれ","検討中","完了済","対応済","提出済","送付済","共有済"].contains(where:t.contains) { return true }
        if t.range(of:#"(ました|済みです|完了です|ましたので|だった|する予定です)[。！!\s]*$"#,options:.regularExpression) != nil { return true }
        return t.range(of:#"\b(?:will not|won't|can't|cannot|may not|will never|will no longer|would|will try to|no longer|already|never|cancelled|canceled|withdrawn|on hold|if|unless|subject to|might|possibly|completed|done)\b"#,options:.regularExpression) != nil
    }
    static func detect(_ text: String) -> Self? {
        let t = text.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
        if ["？","?","要確認","未定","未確定","未解決","未決定","決まっていません","決定していません","未合意","pending"].contains(where: t.contains) { return .question }
        if explicitDecision(t) { return .decision }
        if !excludesAction(t) {
            let request = ["担当します","お願いします","対応します","引き受けます"].contains(where:t.contains)
            let deadline = t.contains("までに") && !t.hasSuffix("までに") && !t.hasSuffix("までに。")
            let commitment = t.range(of:#"\b(?:todo\b|(?:i|we|the team)(?: will|['’]ll)\s+(?!(?:be|probably|possibly|likely)\b)|[a-z]+ will (?:send|review|prepare|share|submit|update|check|deliver|follow up)\b)"#,options:.regularExpression) != nil
            if request || deadline || commitment { return .task }
        }
        if ["にします。","で進めます。"].contains(where:t.hasSuffix), !isUncertain(t) { return .decision }
        return nil
    }
}

func stamp(_ s: Double) -> String {
    let n = s.isFinite ? max(0, Int(s)) : 0
    return String(format: "%02d:%02d", n/60,n%60)
}
struct Line: Identifiable, Codable {
    var id = UUID()
    var source: String
    var seconds: Double
    var end: Double?
    var text: String
    var translation = ""
    var kind: Kind?
    var done = false
    var origin: UUID?
    var originLine: UUID?
    var recognizedText: String?
    var voiceID: String?
    var speaker: String?
    var individualSpeaker: Bool?
    // Older meetings did not distinguish individual names from group edits.
    var protectedSpeaker: Bool { individualSpeaker ?? (speaker != nil) }
    func sameVoice(as other:Line) -> Bool {
        voiceID != nil && voiceID == other.voiceID && source == other.source
    }
    var speakerName: String? {
        if let speaker { return speaker }
        guard let voiceID else { return nil }
        return AppLanguage.voiceLabel(voiceID)
    }
    var displaySource: String {
        guard let speakerName else { return AppLanguage.source(source) }
        return speakerName + (speaker == nil ? ui("（推定）") : "") + " · " + AppLanguage.source(source)
    }
    var label: String { "\(stamp(seconds))  \(displaySource)" }
}
struct SummaryQuote: Identifiable, Codable {
    let id: UUID
    let section: Int
    let seconds: Double
    let text: String
}

struct Meeting: Identifiable, Codable {
    var id = UUID()
    var title: String
    var date = Date()
    var demo = false
    var lines = [Line]()
    var summary = ""
    var summaryTemplate: String?
    var summaryQuotes: [SummaryQuote]?
    var chat = [String]()
    var chatSources: [Int:[UUID]]?
    var folder: String?
    var tags: [String]?
    var open: [Line] { lines.filter { $0.kind == .task && !$0.done } }
    func carryForward(_ ids: Set<UUID>) -> [Line] {
        open.filter { ids.contains($0.id) }.map { task in
            Line(source: "引継ぎ・" + title, seconds: 0, text: task.text, kind: .task,
                 origin: task.origin ?? id, originLine: task.originLine ?? task.id)
        }
    }
    var transcript: String { lines.map { "[\($0.label)] \($0.text)" }.joined(separator: "\n") }
    var markdown: String {
        var parts = ["# \(title)", date.formatted()]
        if !summary.isEmpty { parts.append((AppLanguage.english ? "## AI summary\n\(summary)" : "## AI要約\n\(summary)")) }
        for k in Kind.allCases {
            let items = lines.filter { $0.kind == k }.map {
                "- " + (k == .task ? ($0.done ? "[x] " : "[ ] ") : "") + $0.text + (AppLanguage.english ? " (" + $0.label + ")" : " （" + $0.label + "）")
            }
            if !items.isEmpty { parts.append("## " + ui(k.rawValue) + "\n" + items.joined(separator: "\n")) }
        }
        parts.append(ui("## 文字起こし\n") + lines.map { "**\($0.label)**  \n" + $0.text + ($0.translation.isEmpty ? "" : "  \n" + $0.translation) }.joined(separator: "\n\n"))
        return parts.joined(separator: "\n\n")
    }
    static var example: Meeting {
        var m = Meeting(title: ui("新機能リリース定例"), demo: true)
        m.summary = ui("先行公開は来週火曜が候補です。初日の対象は既存ユーザーに決まりました。")
        for (i,t) in [
            ui("今日は先行公開の日程と、初日にどこまで公開するかを決めましょう。"),
            ui("テストは順調です。月曜に最終チェックをすれば、翌日には出せそうです。"),
            ui("では先行公開は来週の火曜に決定しましょう。初日は既存ユーザー限定で進めます。"),
            ui("月曜の午前までに、私が案内メールの文面を共有します。"),
            ui("問い合わせが増えた場合の一次対応は、誰にお願いしましょうか？"),
            ui("初日の対象は既存ユーザーに決定しました。")
        ].enumerated() {
            m.lines.append(Line(source: i%2 == 0 ? "マイク" : "PC音声", seconds: Double(i*16+3), text: t, kind: Kind.detect(t)))
        }
        return m
    }
}
