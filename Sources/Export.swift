import Foundation

enum Output: String, CaseIterable {
    case ai = "他のAIに要約を依頼（Markdown）"
    case notes = "議事録・翻訳・メモ（Markdown）"
    case text = "文字起こし（TXT）"
    case data = "発言データ（JSON）"
    case subtitles = "字幕（SRT）"

    var suffix: String {
        switch self {
        case .ai: "-AI.md"
        case .notes: ".md"
        case .text: ".txt"
        case .data: ".json"
        case .subtitles: ".srt"
        }
    }
}

extension Line {
    var isSpeech: Bool { ["マイク","PC音声","録音"].contains(source) }
}

extension Meeting {
    var hasSpeech: Bool { lines.contains(where: \.isSpeech) }
    var speech: [Line] { lines.filter(\.isSpeech) }

    func filename(_ format: Output) -> String {
        let safe = title.components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters))
            .joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return (safe.isEmpty ? "TranscribeBar" : String(safe.prefix(60))) + format.suffix
    }

    func output(_ format: Output) throws -> String {
        if format == .notes { return markdown }
        let rows = speech
        guard !rows.isEmpty else { throw Issue(ui("確定した発言がありません。メモは議事録形式で保存できます。")) }
        switch format {
        case .text:
            return rows.map { "[\($0.label)] \($0.text)" }.joined(separator: "\n")
        case .ai:
            return try aiExport(AIOptions()).content
        case .data:
            let records = rows.enumerated().map { SpeechRecord($0.offset,$0.element) }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
            return String(decoding:try encoder.encode(records),as:UTF8.self)
        case .subtitles:
            return srt(rows)
        case .notes: return markdown
        }
    }

    private func srt(_ rows: [Line]) -> String {
        func clock(_ seconds: Double) -> String {
            let ms = Int((max(0,seconds)*1000).rounded())
            return String(format: "%02d:%02d:%02d,%03d", ms/3600000, ms/60000%60, ms/1000%60, ms%1000)
        }
        var cues = [(start:Double,end:Double,text:String)]()
        for (index,row) in rows.enumerated() {
            let next = index+1 < rows.count ? rows[index+1].seconds : row.seconds+4
            let end = max(row.seconds+0.01, row.end ?? min(row.seconds+4, next))
            let text = row.text.components(separatedBy: .newlines).joined(separator: " ")
            if let last = cues.last, last.start == row.seconds {
                cues[cues.count-1].text += "\n[\(row.displaySource)] " + text
                cues[cues.count-1].end = max(last.end,end)
            } else {
                cues.append((row.seconds,end,"[\(row.displaySource)] " + text))
            }
        }
        return cues.enumerated().map { i,c in
            "\(i+1)\n\(clock(c.start)) --> \(clock(c.end))\n\(c.text)\n"
        }.joined(separator:"\n")
    }
}
