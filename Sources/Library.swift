import Foundation

enum LibraryPage: String, CaseIterable {
    case search = "全文検索", tasks = "タスク", ask = "横断AI"
}

struct LibraryFilter: Equatable, Sendable {
    var page = LibraryPage.search
    var query = ""
    var folder: String?  // nil includes all folders, "" selects unfiled meetings
    var tag: String?
    var includeDone = false

    static func parseTags(_ raw:String) -> [String] {
        var seen = Set<String>()
        return raw.components(separatedBy:CharacterSet(charactersIn:",、，\n")).compactMap {
            let tag = $0.trimmingCharacters(in:.whitespacesAndNewlines)
            return !tag.isEmpty && seen.insert(fold(tag)).inserted ? tag : nil
        }
    }
    static func fold(_ text:String) -> String {
        text.folding(options:[.widthInsensitive,.caseInsensitive],locale:Locale(identifier:"ja_JP"))
    }
    var terms:[String] { query.split(whereSeparator:\.isWhitespace).map(String.init) }

    struct Hit: Identifiable, Sendable {
        var meeting:UUID
        var line:Line?
        var label:String
        var text:String
        var chatIndex:Int?
        var id:String { line?.id.uuidString ?? (chatIndex.map { "chat-\($0)" } ?? "summary") }
    }
    struct Group: Identifiable, Sendable {
        var id:UUID
        var title:String
        var date:Date
        var detail:String
        var hits:[Hit]
    }

    func results(_ meetings:[Meeting]) throws -> [Group] {
        let keys = terms.map(Self.fold)
        var groups = [Group]()
        for m in meetings {
            try Task.checkCancellation()
            if let folder, folder != (m.folder ?? "") { continue }
            if let tag, !(m.tags ?? []).contains(tag) { continue }
            if page != .search && m.demo { continue }
            let detail = ([m.folder].compactMap { $0 } + (m.tags ?? []).map { "#" + $0 }).joined(separator:"  ")
            let metadata = Self.fold(m.title + " " + detail)
            let remaining = keys.filter { !metadata.contains($0) }
            func matches(_ text:String) -> Bool {
                if remaining.isEmpty && (keys.isEmpty || page != .search) { return true }
                let folded = Self.fold(text)
                if remaining.isEmpty { return keys.contains(where:folded.contains) }
                return remaining.allSatisfy { folded.contains($0) }
            }
            var hits = [Hit]()
            if page == .search && !keys.isEmpty {
                if matches(m.summary) {
                    hits.append(Hit(meeting:m.id,label:ui("AI要約"),text:m.summary))
                }
                for (index,message) in m.chat.enumerated() where matches(message) {
                    hits.append(Hit(meeting:m.id,label:ui("AIチャット"),text:message,chatIndex:index))
                }
            }
            if page != .search || !keys.isEmpty {
                for (i,line) in m.lines.enumerated() {
                    if i % 128 == 0 { try Task.checkCancellation() }
                    if page == .tasks && (line.kind != .task || (line.done && !includeDone)) { continue }
                    if page == .ask && !line.isSpeech { continue }
                    let original = line.displaySource + " " + line.text
                    let translated = !matches(original)
                    if translated && (page != .search || line.translation.isEmpty || !matches(original + " " + line.translation)) { continue }
                    hits.append(Hit(meeting:m.id,line:line,label:line.label + (translated ? ui(" ・ 訳文") : ""),
                                    text:translated ? line.translation : line.text))
                }
            }
            if hits.isEmpty && (page != .search || !remaining.isEmpty) { continue }
            groups.append(Group(id:m.id,title:m.title,date:m.date,detail:detail,hits:hits))
        }
        return groups
    }
}

enum LibraryAnswer {
    struct Source: Identifiable, Sendable {
        let id:Int
        let title:String
        let date:Date
        let hit:LibraryFilter.Hit
        let excerpt:String
    }
    // Keep English words searchable in mixed-language speech, including
    // transcripts with curly apostrophes and Japanese punctuation.
    private static let stopWords: Set<String> = [
        "a","the","are","is","was","were","what","when","who","where","why","how",
        "to","of","in","for","we","did","do","on","an","and"
    ]
    private static func tokens(_ text:String) -> Set<String> {
        let folded = LibraryFilter.fold(text)
        let latin = folded.split { !$0.isASCII || !$0.isLetter }
        var words = Set(latin.map(String.init)).subtracting(stopWords)
        let chars = folded.filter { $0.isLetter && !$0.isASCII }
        for (a,b) in zip(chars,chars.dropFirst()) { words.insert(String([a,b])) }
        for number in folded.split(whereSeparator:{ !$0.isNumber }) {
            words.insert("#" + number)
        }
        return words
    }
    static func sources(_ groups:[LibraryFilter.Group], question:String, includeReplies:Bool = true) throws -> [Source] {
        let keywords = tokens(question).subtracting(["です","すか","ます","した","する","しま","くだ","ださ","さい"])
        func relevance(_ text:String) -> Int {
            keywords.intersection(tokens(text)).reduce(0) { $0 + ($1.hasPrefix("#") ? 4 : 1) }
        }
        let target = Kind.detect(question.replacingOccurrences(of:"？",with:"").replacingOccurrences(of:"?",with:""))
        struct Candidate {
            let group:LibraryFilter.Group
            let hit:LibraryFilter.Hit
            let score:Int
            let excerpt:String
        }
        var ranked = [[Candidate]]()
        for group in groups {
            var top = [Candidate]()
            let titleScore = min(4,relevance(group.title))
            for hit in group.hits {
                try Task.checkCancellation()
                guard let line = hit.line, line.isSpeech else { continue }
                let bonus = target != nil && target == line.kind ? 2 : 0
                var rest = hit.text[...]
                var best = -1, excerpt = ""
                while !rest.isEmpty {
                    let part = String(rest.prefix(160))
                    let score = relevance(part)
                    if score > best { best = score; excerpt = part }
                    if rest.dropFirst(160).isEmpty { break }
                    rest = rest.dropFirst(135)
                }
                if excerpt.isEmpty { continue }
                let candidate = Candidate(group:group,hit:hit,score:best + bonus + titleScore,excerpt:excerpt)
                if let index = top.firstIndex(where:{ $0.score < candidate.score }) {
                    top.insert(candidate,at:index)
                } else if top.count < 8 { top.append(candidate) }
                if top.count > 8 { top.removeLast() }
            }
            // The most relevant hit can be a question. Keep the following
            // response within the same filtered group even if it shares no words.
            if includeReplies, let first = top.first, first.score > 0,
               first.excerpt.contains(where: { "？?".contains($0) }),
               let index = group.hits.firstIndex(where:{ $0.id == first.hit.id }),
               group.hits.indices.contains(index+1) {
                let next = group.hits[index+1]
                if next.line?.isSpeech == true && !next.text.isEmpty {
                    top.removeAll { $0.hit.id == next.id }
                    top.insert(Candidate(group:group,hit:next,score:first.score,excerpt:String(next.text.prefix(160))),at:1)
                }
            }
            if !top.isEmpty { ranked.append(top) }
        }
        ranked.sort { $0[0].score > $1[0].score }
        // Broad questions with no lexical matches still need representative excerpts.
        let hasMatches = (ranked.first?.first?.score ?? 0) > 0
        var chosen = [Source]()
        // Give each meeting a turn before filling remaining slots with additional evidence.
        for round in 0..<8 {
            for list in ranked where list.count > round {
                let item = list[round]
                if hasMatches && item.score == 0 { continue }
                chosen.append(Source(id:chosen.count+1,title:item.group.title,date:item.group.date,hit:item.hit,excerpt:item.excerpt))
                if chosen.count == 8 { return chosen }
            }
        }
        return chosen
    }

    // Search all speech, preferring later corrections on ties. Keep adjacent
    // answers such as "火曜日です" even if only the question contains the keyword.
    static func meetingSources(_ meeting: Meeting, question: String) throws -> [Source] {
        let hits = meeting.lines.filter(\.isSpeech).map {
            LibraryFilter.Hit(meeting:meeting.id, line:$0, label:$0.label, text:$0.text)
        }
        let group = LibraryFilter.Group(id:meeting.id,title:"",date:meeting.date,detail:"",hits:hits.reversed())
        let ranked = try sources([group],question:question,includeReplies:false)
        var chosen = Array(ranked.prefix(4))
        for item in ranked.prefix(2) {
            guard let index = hits.firstIndex(where: { $0.id == item.hit.id }) else { continue }
            for neighbor in [index+1,index-1] where hits.indices.contains(neighbor) && chosen.count < 6 {
                let hit = hits[neighbor]
                if !chosen.contains(where:{ $0.hit.id == hit.id }) {
                    chosen.append(Source(id:chosen.count+1,title:"",date:meeting.date,hit:hit,excerpt:String(hit.text.prefix(160))))
                }
            }
        }
        return chosen.sorted { ($0.hit.line?.seconds ?? 0) < ($1.hit.line?.seconds ?? 0) }
    }

    static func answer(_ question:String, sources:[Source], ollama:Ollama? = nil) async throws -> String {
        guard !sources.isEmpty else { throw Issue(ui("対象の発言がありません。")) }
        let groups = Dictionary(grouping:sources,by:{ $0.hit.meeting })
        let text = groups.values.sorted { $0[0].date < $1[0].date }.map { group in
            let meeting = group[0]
            let turns = group.sorted { ($0.hit.line?.seconds ?? 0) < ($1.hit.line?.seconds ?? 0) }
            let transcript = turns.map { "[\($0.id)] \($0.hit.label.prefix(45))\n\($0.excerpt)" }.joined(separator:"\n")
            return (AppLanguage.english ? "Meeting \(meeting.date.formatted()) \(meeting.title.prefix(35))\n\(transcript)" : "会議 \(meeting.date.formatted()) \(meeting.title.prefix(35))\n\(transcript)")
        }.joined(separator:"\n\n")
        return try await MeetingAI(ollama:ollama).answer(.meeting,ui("発言抜粋\n") + text + ui("\n質問\n") + question)
    }
}
