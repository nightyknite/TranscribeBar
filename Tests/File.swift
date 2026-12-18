import Foundation

@main struct FileTest {
    @MainActor static func main() async throws {
        var lines = [String]()
        try await transcribeFile(URL(fileURLWithPath:CommandLine.arguments[1]),language:"ja-JP") { _,text,final,_,_,_ in
            if final { lines += Kind.sentences(text) }
        }
        print(lines)
        precondition(lines.compactMap(Kind.detect) == [.decision,.task])
    }
}
