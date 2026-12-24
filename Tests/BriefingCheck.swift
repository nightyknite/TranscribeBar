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
        let routine = ["おはようございます。","よろしくお願いします。","ありがとうございます。","はい。",
                       "質問はありますか？","聞こえますか？","画面は見えますか？","以上です。",
                       "Thank you.","OK.","Any questions?","Can you hear me?"]
        for text in routine {
            let line = Line(source:"マイク",seconds:0,text:text)
            for topic in [0,1] {
                precondition(LocalSummary.evidence([line],previous:[],topic:topic,followUp:1).isEmpty,text)
            }
        }
        for text in ["納期はいつですか？","質問は顧客から来ていますか？","はい、明日までに共有します。",
                     "Can you send the slides?","Any questions about the budget?"] {
            let line = Line(source:"PC音声",seconds:1,text:text)
            let result = LocalSummary.evidence([greeting,line],previous:[],topic:2,followUp:0)
            precondition(result.map(\.id) == [line.id],text)
        }
        let confirmed = Line(source:"PC音声",seconds:76,text:"開始日は来週火曜に決定しました。")
        let records = pending.map { Line(source:"マイク",seconds:1,text:$0) } + [
            confirmed, Line(source:"メモ",seconds:1,text:"佐藤さんに決定しました。"),
            Line(source:"引継ぎ・過去",seconds:2,text:"前の担当に確定しました。")]
        let quotes = LocalSummary.evidence(records, previous:[], topic:999, followUp:1)
        precondition(quotes.filter { $0.section == 1 }.map(\.id) == [confirmed.id])
        precondition(quotes.allSatisfy { q in records.contains { $0.isSpeech && $0.id == q.id && $0.text == q.text } })
        precondition(LocalSummary.evidence([confirmed],previous:quotes,topic:1,followUp:0).count == quotes.count)
        let negatives = ["金曜までに提出しません。","月曜までに送付しました。","よろしくお願いします。",
                         "仮に承認された場合は対応します。","I will not send the report.","We’ll submit if approved.",
                         "It will rain tomorrow.","The report is already done.","The deadline is on hold."]
        for text in negatives {
            precondition(Kind.detect(text) != .task, text)
            let row = Line(source:"録音",seconds:3,text:text)
            let selected = LocalSummary.evidence([row],previous:[],topic:0,followUp:1)
            precondition(selected.allSatisfy { $0.section == 0 },text)
        }
        for text in ["金曜までに提出します。","レビューをお願いします。","I’ll send the draft.","Sam will review the budget."] {
            precondition(Kind.detect(text) == .task,text)
        }
        for text in ["We agreed to consider Friday.","担当は不合意です。","新案は取り下げで未決定です。"] {
            precondition(!Kind.explicitDecision(text),text)
        }
        func speech(_ t:Double, _ text:String) -> Line { Line(source:"録音",seconds:t,text:text) }
        let start = speech(10,"公開日は火曜に決定しました。")
        let other = speech(11,"発売日は水曜に決定しました。")
        let correction = speech(20,"訂正、公開日は木曜に変更しました。")
        let revise = speech(30,"公開日の決定を撤回します。")
        let before = LocalSummary.evidence([start,other],previous:[],topic:1,followUp:0)
        let after = LocalSummary.evidence([correction],previous:before,topic:1,followUp:1)
        precondition(after.map(\.id) == [other.id,correction.id])
        let final = LocalSummary.evidence([revise],previous:after,topic:0,followUp:0)
        precondition(final.filter { $0.section == 1 }.map(\.id) == [other.id])
        precondition(final.first?.text == revise.text && final.first?.seconds == 30)
        precondition(LocalSummary.evidence([start],previous:final,topic:1,followUp:0).map(\.id) == final.map(\.id))
        for text in ["公開日は金曜に変更しますか？","公開日は金曜に仮決定です。","公開日の決定を撤回しません。","先ほどの決定を撤回します。"] {
            let unchanged = LocalSummary.evidence([speech(13,text)],previous:before,topic:0,followUp:0)
            precondition(unchanged.filter { $0.section == 1 }.map(\.id) == [start.id,other.id],text)
        }
        let owners = [speech(1,"担当は山田さんに決定しました。"),speech(2,"担当は佐藤さんに決定しました。")]
        precondition(LocalSummary.evidence(owners,previous:[],topic:0,followUp:0).map(\.id) == owners.map(\.id))
        let english = [speech(1,"The launch date is confirmed for Wednesday."),speech(2,"The launch date is postponed.")]
        let moved = speech(2,"The launch date has been moved to Friday.")
        let updated = LocalSummary.evidence([english[0],moved],previous:[],topic:0,followUp:0)
        precondition(updated.map(\.id) == [moved.id] && updated.first?.section == 1)
        let result = LocalSummary.evidence(english,previous:[],topic:0,followUp:0)
        precondition(result.map(\.id) == [english[1].id] && result.first?.section == 0)
        let corrections = [
            (start,"公開日を木曜に変更しました。",1),
            (start,"訂正します。公開日は金曜に決定しました。",1),
            (start,"公開日は金曜に変更となりました。",1),
            (start,"公開日は火曜ではなく金曜に決定しました。",1),
            (start,"公開日を延期します。",0),
            (start,"公開日を取り消します。",0),
            (english[0],"The launch date was moved to Friday.",1),
            (english[0],"We moved the launch date to Friday.",1),
            (english[0],"Correction: the launch date is confirmed for Friday.",1)
        ]
        for (old,text,section) in corrections {
            let newer = speech(40,text)
            let prior = LocalSummary.evidence([old,other],previous:[],topic:0,followUp:0)
            let next = LocalSummary.evidence([newer],previous:prior,topic:1,followUp:1)
            precondition(next.count == 2 && next.contains { $0.id == other.id },text)
            precondition(next.contains { $0.id == newer.id && $0.text == text && $0.section == section },text)
            let together = LocalSummary.evidence([old,other,newer],previous:[],topic:3,followUp:3)
            precondition(together.map(\.id) == next.map(\.id),text)
        }
        let uncertain = ["公開日は仮で金曜に決定しました。","公開日は承認が下りれば金曜に変更します。",
                         "公開日は来週までに決定します。","公開日は金曜にほぼ確定です。",
                         "公開日を木曜に変更しましたか？","公開日を延期しません。",
                         "We agreed to explore Friday.","We decided to launch once approved.",
                         "We moved the launch date to Friday if approved.",
                         "The launch date is confirmed for Friday pending approval."]
        let preserved = LocalSummary.evidence([start,english[0]],previous:[],topic:0,followUp:0)
        for text in uncertain {
            let next = LocalSummary.evidence([speech(40,text)],previous:preserved,topic:1,followUp:0)
            precondition(next.filter { $0.section == 1 }.map(\.id) == preserved.map(\.id),text)
        }
        precondition(Kind.explicitDecision("金曜までに提出することで合意しました。"))
        for (old,option,newer) in [(start,uncertain[1],correction),(english[0],uncertain[8],moved)] {
            let proposal = speech((old.seconds + newer.seconds)/2,option)
            let prior = LocalSummary.evidence([old,proposal,other],previous:[],topic:2,followUp:0)
            precondition(prior.contains { $0.id == proposal.id && $0.section == 0 })
            let next = LocalSummary.evidence([newer],previous:prior,topic:0,followUp:0)
            precondition(next.map(\.id) == [other.id,newer.id])
        }
        let ambiguous = LocalSummary.evidence(owners + [speech(4,"担当を鈴木さんに変更しました。")],previous:[],topic:0,followUp:0)
        precondition(owners.allSatisfy { owner in ambiguous.contains { $0.id == owner.id } })
        print("Japanese and English commitments, corrections, withdrawal and unrelated decisions OK")
        let long = Line(source:"録音",seconds:17,text:String(repeating:"音",count:3000))
        let chunks = LocalSummary.chunks([long][...])
        precondition(chunks.count == 3 && chunks.allSatisfy { $0.count <= 1050 && $0.hasPrefix("[00:17") })
        precondition(chunks.joined().filter { $0 == "音" }.count == 3003)
        print("6 templates, safe filenames, consistent aliases, masking, JSONL, summary deduplication and chunking OK")
    }
}
