import CryptoKit
import Foundation

@MainActor final class OllamaRuntime {
    static let shared = OllamaRuntime(directory: URL.applicationSupportDirectory.appending(path:"JotBaton/Ollama"))
    private static let release = "0.40.24"
    nonisolated private static let digest = "c80e7b0e96d5ba001f5c3a46c4d9eab36274c8a108c1523d093f68d0550a8eb1"
    private let directory: URL
    private let installedExecutables: [URL]
    private var server: Process?

    init(directory: URL, installedExecutables: [URL] = [
        "/Applications/Ollama.app/Contents/Resources/ollama", "/opt/homebrew/bin/ollama", "/usr/local/bin/ollama"
    ].map { URL(fileURLWithPath:$0) }) {
        self.directory = directory
        self.installedExecutables = installedExecutables
    }

    private var installDirectory: URL { directory.appending(path:"bin-" + Self.release) }
    private var managedExecutable: URL { installDirectory.appending(path:"ollama") }
    var needsInstall: Bool { executable == nil }

    private var executable: URL? {
        ([managedExecutable] + installedExecutables).first { FileManager.default.isExecutableFile(atPath:$0.path) }
    }

    func install(archive: URL? = nil) async throws {
        guard needsInstall else { return }
        let destination = installDirectory
        let source = URL(string:"https://github.com/ollama/ollama/releases/download/v\(Self.release)/ollama-darwin.tgz")!
        let temporary: URL
        if let archive {
            temporary = archive
        } else {
            let (file, response) = try await URLSession.shared.download(from:source)
            temporary = file
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                try? FileManager.default.removeItem(at:file)
                throw Ollama.Failure(ui("Ollamaを取得できません。時間をおいて再試行してください。"))
            }
        }
        defer { if archive == nil { try? FileManager.default.removeItem(at:temporary) } }
        try Task.checkCancellation()
        try await Task.detached(priority:.userInitiated) {
            try Self.extract(temporary, to:destination)
        }.value
    }

    nonisolated private static func extract(_ archive: URL, to destination: URL) throws {
        let handle = try FileHandle(forReadingFrom:archive)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount:1024 * 1024), !chunk.isEmpty {
            hash.update(data:chunk)
        }
        guard hash.finalize().map({ String(format:"%02x",$0) }).joined() == digest else {
            throw Ollama.Failure(ui("Ollamaの取得ファイルを検証できませんでした。"))
        }
        let staging = destination.deletingLastPathComponent().appending(path:UUID().uuidString)
        try FileManager.default.createDirectory(at:staging,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:staging) }
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath:"/usr/bin/tar")
        tar.arguments = ["-xzf", archive.path, "-C", staging.path]
        tar.standardOutput = FileHandle.nullDevice
        tar.standardError = FileHandle.nullDevice
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0, FileManager.default.isExecutableFile(atPath:staging.appending(path:"ollama").path) else {
            throw Ollama.Failure(ui("Ollamaを展開できませんでした。空き容量を確認してください。"))
        }
        do { try FileManager.default.moveItem(at:staging,to:destination) }
        catch {
            // Another copy of the app can finish installing first.
            guard FileManager.default.isExecutableFile(atPath:destination.appending(path:"ollama").path) else { throw error }
        }
    }

    func models(_ client: Ollama = Ollama()) async throws -> [String] {
        do { return try await client.models() }
        catch let failure as Ollama.Failure where failure.connectionRefused {
            try start()
        }
        catch let failure as Ollama.Failure where failure.timedOut && server?.isRunning == true {}
        let deadline = ContinuousClock.now.advanced(by:.seconds(20))
        while ContinuousClock.now < deadline {
            try await Task.sleep(for:.milliseconds(250))
            do { return try await client.models() }
            catch let failure as Ollama.Failure where failure.connectionRefused || failure.timedOut {
                if server?.isRunning != true { break }
            }
        }
        throw Ollama.Failure(ui("Ollamaを起動できませんでした。AI設定から再試行してください。"))
    }

    private func start() throws {
        if server?.isRunning == true { return }
        guard let executable else {
            throw Ollama.Failure(ui("「Ollamaを準備」で本体を取得してください。"))
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["serve"]
        // Do not inherit endpoint, registry or loader overrides from the launching shell.
        var environment = ProcessInfo.processInfo.environment.filter { $0.key == "HOME" }
        environment["PATH"] = "/usr/bin:/bin"
        environment["OLLAMA_HOST"] = "127.0.0.1:11434"
        environment["OLLAMA_NO_CLOUD"] = "1"
        environment["OLLAMA_KEEP_ALIVE"] = "1m"
        if executable == managedExecutable {
            let models = directory.appending(path:"models")
            try FileManager.default.createDirectory(at:models,withIntermediateDirectories:true)
            environment["OLLAMA_MODELS"] = models.path
        }
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        #if TESTING
        process.standardError = ProcessInfo.processInfo.arguments.contains("--managed") ? FileHandle.standardError : FileHandle.nullDevice
        #else
        process.standardError = FileHandle.nullDevice
        #endif
        do { try process.run() }
        catch { throw Ollama.Failure(ui("Ollamaを起動できませんでした。AI設定から再試行してください。")) }
        server = process
    }

    func stop() {
        if let server, server.isRunning { server.terminate() }
        server = nil
    }
}
