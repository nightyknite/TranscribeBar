import Foundation

// Only the loopback daemon may receive a transcript. Refuse redirects, proxies,
// remote model aliases and daemons that cannot attest to local-only mode.
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct Ollama: Sendable {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
        let connectionRefused: Bool
        let timedOut: Bool
        init(_ message: String, connectionRefused: Bool = false, timedOut: Bool = false) {
            self.message = message
            self.connectionRefused = connectionRefused
            self.timedOut = timedOut
        }
    }
    private struct Status: Decodable {
        struct Cloud: Decodable { let disabled: Bool }
        let cloud: Cloud
    }
    private struct Tags: Decodable {
        struct Model: Decodable {
            let name: String
            let remote_model: String?
            let remote_host: String?
        }
        let models: [Model]
    }
    private struct Reply: Decodable {
        struct Message: Decodable { let content: String }
        let message: Message
        let done: Bool
        let done_reason: String?
    }

    static let address = "http://127.0.0.1:11434"
    private static func loopbackSession(timeout: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = timeout
        return URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }
    private static let session = loopbackSession(timeout:150)
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    let model: String
    let transport: Transport
    init(_ model: String = "", transport: @escaping Transport = { try await session.data(for:$0) }) {
        self.model = model
        self.transport = transport
    }
    private func call<T: Decodable>(_ endpoint: String, body: [String:Any]? = nil) async throws -> T {
        let url = URL(string:Self.address + "/api/" + endpoint)!
        var request = URLRequest(url:url, timeoutInterval:body == nil ? 5 : 120)
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField:"Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject:body)
        }
        let data: Data
        let response: URLResponse
        do {
            try Task.checkCancellation()
            (data,response) = try await transport(request)
        } catch {
            try Task.checkCancellation()
            if (error as? URLError)?.code == .timedOut {
                throw Failure(body == nil ? ui("Ollamaへの接続がタイムアウトしました。") :
                              ui("Ollamaの応答がタイムアウトしました。軽いモデルをお試しください。"), timedOut:true)
            }
            throw Failure(ui("Ollamaに接続できません。AI設定から再接続してください。"),
                          connectionRefused:(error as? URLError)?.code == .cannotConnectToHost)
        }
        guard let http = response as? HTTPURLResponse, http.url == url, http.statusCode == 200 else {
            if endpoint == "status" { throw Failure(ui("Ollamaのローカル専用モードを確認できません。Ollamaを更新してください。")) }
            throw Failure(ui("Ollamaの処理に失敗しました。AI設定でモデルと接続を確認してください。"))
        }
        guard let value = try? JSONDecoder().decode(T.self, from:data) else { throw Failure(ui("Ollamaの応答を読み取れません。")) }
        return value
    }

    func models() async throws -> [String] {
        let status: Status = try await call("status")
        guard status.cloud.disabled else { throw Failure(ui("Ollamaのクラウド機能が有効です。ローカル専用モードで起動してください。")) }
        let tags: Tags = try await call("tags")
        return Set(tags.models.compactMap { item -> String? in
            guard item.remote_host == nil, item.remote_model == nil, !item.name.isEmpty,
                  !item.name.lowercased().contains("cloud") else { return nil }
            return item.name
        }).sorted()
    }

    static let recommended = "qwen3:4b"

    @MainActor static func pullRecommended(progress: (Double?) -> Void) async throws {
        let client = Ollama()
        if try await client.models().contains(recommended) { return }
        let url = URL(string:address + "/api/pull")!
        var request = URLRequest(url:url,timeoutInterval:120)
        request.httpMethod = "POST"
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.httpBody = try JSONEncoder().encode(["model":recommended])
        let session = loopbackSession(timeout:7200)
        defer { session.invalidateAndCancel() }
        let (bytes,response) = try await session.bytes(for:request)
        guard let http = response as? HTTPURLResponse, http.url == url, http.statusCode == 200 else {
            throw Failure(ui("モデルの取得を開始できませんでした。"))
        }
        struct Update: Decodable {
            var status: String?
            var total: Double?
            var completed: Double?
            var error: String?
        }
        for try await line in bytes.lines {
            try Task.checkCancellation()
            let update = try JSONDecoder().decode(Update.self,from:Data(line.utf8))
            if update.error != nil { break }
            if update.status == "success", try await client.models().contains(recommended) { return }
            if let total = update.total, total > 0, let completed = update.completed {
                progress(max(0,min(1,completed / total)))
            } else {
                progress(nil)
            }
        }
        throw Failure(ui("モデルを取得できませんでした。接続と空き容量を確認してください。"))
    }

    func chat(_ instructions: String, _ prompt: String) async throws -> String {
        let text = try await structured(instructions + ui("\nanswer には日本語の最終回答だけを入れてください。"), prompt,
                                        fields:[("answer",ui("質問への簡潔な回答"))])
        guard let reply = try? JSONDecoder().decode([String:String].self,from:Data(text.utf8)),
              let answer = reply["answer"]?.trimmingCharacters(in:.whitespacesAndNewlines),
              !answer.isEmpty, !answer.lowercased().contains("<think>"), !answer.lowercased().contains("</think>") else {
            throw Failure(ui("Ollamaの回答本文を取得できません。質問を短くするかモデルを変更してください。"))
        }
        return answer
    }

    func structured(_ instructions: String, _ prompt: String, fields: [(String,String)], integers: Bool = false) async throws -> String {
        guard try await OllamaRuntime.shared.models(self).contains(model) else { throw Failure(ui("選択したローカルモデルがありません。AI設定で選び直してください。")) }
        var body: [String:Any] = [
            "model": model, "stream": false, "think": false,
            "options": ["temperature":0, "num_ctx":4096, "num_predict": integers ? 128 : 850],
            "messages": [["role":"system","content":instructions],["role":"user","content":prompt]]
        ]
        let properties = Dictionary(uniqueKeysWithValues: fields.map { name,hint in
            (name, ["type":integers ? "integer" : "string", "description":hint])
        })
        body["format"] = ["type":"object", "properties":properties, "required":fields.map { $0.0 }, "additionalProperties":false] as [String:Any]
        let response: Reply = try await call("chat",body:body)
        let content = response.message.content.trimmingCharacters(in:.whitespacesAndNewlines)
        guard response.done, response.done_reason != "length", !content.isEmpty else {
            throw Failure(ui("Ollamaの回答が空か、途中で終了しました。質問を短くするかモデルを変更してください。"))
        }
        return content
    }
}
