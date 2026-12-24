import Foundation
@main struct Exports {
    static func main() throws {
        var m = Meeting(title:"試験/2026:12")
        precondition(!m.hasSpeech)
        m.lines = [Line(source:"メモ",seconds:0,text:"会議前のメモ")]
        precondition(!m.hasSpeech)
        for format in Output.allCases {
            let result = try? m.output(format)
            if format == .notes { precondition(result?.contains("会議前のメモ") == true) }
            else { precondition(result == nil) }
        }
        m.summary = "要約のみ"
        m.chat = ["チャットのみ"]
        m.lines = [
            Line(source:"マイク",seconds:2.125,end:5.5,text:"第一文。",translation:"翻訳のみ"),
            Line(source:"マイク",seconds:2.125,end:5.5,text:"第二文。"),
            Line(source:"メモ",seconds:7,text:"メモのみ"),
            Line(source:"引継ぎ・会議",seconds:7,text:"宿題のみ"),
            Line(source:"PC音声",seconds:3672.5,text:"ありがとう。\n次の行")
        ]
        precondition(m.hasSpeech)
        for format in Output.allCases {
            let doc = try m.output(format)
            let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + m.filename(format))
            try doc.write(to:url,atomically:true,encoding:.utf8)
            let read = try String(contentsOf:url,encoding:.utf8)
            precondition(read == doc && read.contains("第一文") && read.contains("ありがとう"))
            if format != .notes { precondition(!read.contains("のみ")) }
            if format == .data {
                let rows = try JSONSerialization.jsonObject(with: Data(read.utf8)) as! [[String:Any]]
                precondition(rows.count == 3)
            }
            if format == .subtitles {
                precondition(read.contains("00:00:02,125 --> 00:00:05,500") && read.contains("01:01:12,500"))
                precondition(read.components(separatedBy:" --> ").count == 3)
            }
            print(format.rawValue,"OK")
        }
    }
}
