import Speech
import Foundation
@main struct Prepare {
    static func main() async throws {
        guard let loc = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "ja-JP")) else { print("unsupported"); return }
        print(loc.identifier)
        let module = SpeechTranscriber(locale: loc, preset: .progressiveTranscription)
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [module]) { try await req.downloadAndInstall() }
        print("Installed")
    }
}
