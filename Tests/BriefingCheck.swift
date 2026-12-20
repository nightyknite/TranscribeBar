import Foundation

@main struct BriefingCheck {
    static func main() throws {
        var meeting = Meeting(title:"機密タイトル")
        meeting.summary = "既存要約"
        meeting.chat = ["チャットだけ"]
        let raw = "田中さんの連絡先は a+b@example.org、０９０－１２３４－５６７８。内線は03(1234)5678。横浜商事🌸、〒123-4567。"
        meeting.lines = [
            Line(source:"マイク",seconds:1,end:3,text:raw,translation:"訳文だけ",recognizedText:"補正前",speaker:"田中"),
            Line(source:"PC音声",seconds:3,end:7,text:"田中、横浜商事🌸 https://example.org/path?q=abc\n```\n+81 90 1234 5678",voiceID:"話者A"),
            Line(source:"メモ",seconds:7,text:"個人用メモ"),
            Line(source:"引継ぎ・営業",seconds:0,text:"過去会議")
        ]
        let terms = "横浜商事🌸\n横浜\nexample\n[abc]."
        for template in SummaryTemplate.allCases {
            let options = AIOptions(template:template,custom:"田中の話を [abc]. とともに要約。",terms:terms)
            let doc = try meeting.aiExport(options)
            precondition(doc.count == 2 && doc.replacements >= 10 && doc.content.contains(template.rawValue))
            precondition(!doc.filename.contains(meeting.title))
            for secret in [meeting.title,meeting.summary,"チャットだけ","訳文だけ","個人用メモ","補正前","過去会議","田中","横浜","商事","[abc].","example","1234","１２３４","4567","話者A","a+b@","q=abc"] {
                precondition(!doc.content.contains(secret),"Leaked: " + secret)
            }
            let body = doc.content.components(separatedBy:"```jsonl\n")[1]
            let lines = body.components(separatedBy:"\n```")[0].split(separator:"\n")
            precondition(lines.count == 2)
            let records = try lines.map { try JSONSerialization.jsonObject(with:Data($0.utf8)) as! [String:Any] }
            let name = records[0]["speaker"] as! String
            precondition(name != records[1]["speaker"] as? String)
            precondition((records[1]["text"] as! String).contains(name))
            precondition(records[0]["speakerEstimated"] as? Bool == false && records[1]["speakerEstimated"] as? Bool == true)
            precondition(records[1]["startSeconds"] as? Double == 3)
        }
        let plain = try meeting.aiExport(AIOptions(mask:false))
        let overlap = try Meeting(title:"テスト",lines:[Line(source:"録音",seconds:0,text:"横浜商事株式会社")])
            .aiExport(AIOptions(terms:"横浜商事\n商事株式会社"))
        precondition(!overlap.content.contains("株式会社") && overlap.replacements == 1)
        precondition(plain.replacements == 0 && plain.content.contains("田中") && plain.content.contains("example.org"))
        let safe = try meeting.output(.ai)
        precondition(!safe.contains("田中") && !safe.contains("example.org"))
        let json = try meeting.output(.data)
        precondition(json.contains("田中") && meeting.lines[0].text == raw)
        precondition((try? meeting.aiExport(AIOptions(template:.custom,custom:"  "))) == nil)
        precondition((try? Meeting(title:"空").aiExport(AIOptions())) == nil)
        let repeated = "来週に決定しました。月曜までに資料を作成します。"
        let clean = LocalSummary.format([repeated,repeated,repeated],headings:SummaryTemplate.meeting.headings,meeting:true)
        precondition(clean.components(separatedBy:"決定しました").count == 2 && clean.contains("【次の行動・未解決事項】"))
        let split = LocalSummary.format(["予算は1.5万円。予算は15万円。",repeated,""],headings:SummaryTemplate.meeting.headings,meeting:true)
        precondition(split.contains("1.5万円") && split.contains("15万円"))
        precondition(split.hasSuffix("【決定事項】\n来週に決定しました。\n\n【次の行動・未解決事項】\n月曜までに資料を作成します。"))
        let pending = ["担当は未決定です。","山田さんに決定しましょう。","担当者は田中さんに決定しましたか？",
                       "営業部に決定していません。","予算は仮決定です。","サポートチームに担当をお願いする予定です。"]
        precondition(!pending.contains(where: Kind.explicitDecision))
        let conditional = ["暫定で金曜に決定しました。","条件付きで合意しました。","一旦この案で進めます。",
                           "We agreed to launch if approved.", "We decided on Friday but later cancelled."]
        precondition(conditional.allSatisfy { !Kind.explicitDecision($0) && Kind.detect($0) != .decision })
        precondition(Kind.explicitDecision("We agreed to launch on Friday."))
        let greeting = Line(source:"マイク",seconds:0,text:"おはようございます。")
        for topic in [0, -1, 999] {
            precondition(LocalSummary.evidence([greeting],previous:[],topic:topic,followUp:0).isEmpty)
        }
        let confirmed = Line(source:"PC音声",seconds:76,text:"開始日は来週火曜に決定しました。")
        let records = pending.map { Line(source:"マイク",seconds:1,text:$0) } + [
            confirmed, Line(source:"メモ",seconds:1,text:"佐藤さんに決定しました。"),
            Line(source:"引継ぎ・過去",seconds:2,text:"前の担当に確定しました。")]
        let quotes = LocalSummary.evidence(records, previous:[], topic:999, followUp:1)
        precondition(quotes.filter { $0.section == 1 }.map(\.id) == [confirmed.id])
        precondition(quotes.allSatisfy { q in records.contains { $0.isSpeech && $0.id == q.id && $0.text == q.text } })
        precondition(LocalSummary.evidence([confirmed],previous:quotes,topic:1,followUp:0).count == quotes.count)
        let long = Line(source:"録音",seconds:17,text:String(repeating:"音",count:3000))
        let chunks = LocalSummary.chunks([long][...])
        precondition(chunks.count == 3 && chunks.allSatisfy { $0.count <= 1050 && $0.hasPrefix("[00:17") })
        precondition(chunks.joined().filter { $0 == "音" }.count == 3003)
        print("6 templates, safe filenames, consistent aliases, masking, JSONL, summary deduplication and chunking OK")
    }
}
