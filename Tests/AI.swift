import FoundationModels
@main struct CheckAI {
    static func main() async throws {
        let session = LanguageModelSession(instructions: "会議記録から質問に日本語で答えてください。発言時刻も添えてください。")
        let answer = try await session.respond(to: Meeting.example.transcript + "\n先行公開はいつですか？")
        print(answer.content)
    }
}
