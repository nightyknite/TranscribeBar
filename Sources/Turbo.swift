#if WHISPER
import Foundation
import CryptoKit
import Observation

enum TurboModel {
    static let name = "ggml-large-v3-turbo-q5_0.bin"
    static let location = URL.applicationSupportDirectory.appending(path:"JotBaton/Models/" + name)
    static let source = URL(string:"https://huggingface.co/ggerganov/whisper.cpp/resolve/main/" + name)!
    static let digest = "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"

    static func available(at url: URL = location) -> Bool {
        (try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) == 574041195
    }

    static func install(at destination: URL = location) async throws {
        let session = URLSession(configuration:.ephemeral)
        defer { session.invalidateAndCancel() }
        let (file,response) = try await session.download(from:source)
        defer { try? FileManager.default.removeItem(at:file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Issue(ui("Turboを取得できませんでした。通信環境を確認してください。"))
        }
        try publish(file, at:destination)
    }

    // Never expose a partial or unverified download to a new capture.
    static func publish(_ file: URL, at destination: URL) throws {
        try Task.checkCancellation()
        let data = try Data(contentsOf:file,options:.mappedIfSafe)
        guard available(at:file), SHA256.hash(data:data).map({ String(format:"%02x",$0) }).joined() == digest else {
            throw Issue(ui("Turboの検証に失敗しました。再ダウンロードしてください。"))
        }
        let fm = FileManager.default
        let folder = destination.deletingLastPathComponent()
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let temp = folder.appending(path:UUID().uuidString)
        defer { try? fm.removeItem(at:temp) }
        try fm.moveItem(at:file,to:temp)
        try Task.checkCancellation()
        if fm.fileExists(atPath:destination.path) {
            _ = try fm.replaceItemAt(destination,withItemAt:temp)
        } else {
            try fm.moveItem(at:temp,to:destination)
        }
    }
}

@MainActor @Observable final class TurboDownload {
    var installed = TurboModel.available()
    var failure = ""
    private var job: Task<Void,Never>?
    var running: Bool { job != nil }

    func start(_ select: @escaping @MainActor () -> Void) {
        guard !running else { return }
        failure = ""
        job = Task {
            defer { job = nil }
            do {
                try await TurboModel.install()
                installed = true
                if !Task.isCancelled { select() }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }

    func cancel() {
        job?.cancel()
        failure = ""
    }
}
#endif
