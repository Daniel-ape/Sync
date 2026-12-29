import Foundation
import JavaScriptCore

/// Runs one package in its own JavaScript context. A package can only reach what `host` offers:
/// web requests, its own small storage, timers and the log.
final class PackageRuntime: NSObject, URLSessionTaskDelegate {
    private struct HTTPRequest: Decodable {
        var url: String
        var method: String
        var headers: [String: String]
        var body: String?
        var timeout: Double
        var binary: Bool
        var followRedirects: Bool
    }

    private let queue = DispatchQueue(label: "package-runtime")
    private let context: JSContext
    private let storageKey: String
    private let onLog: (String, String) -> Void
    private var session: URLSession!
    private var waiting: [Int: CheckedContinuation<String, Error>] = [:]
    private var parts: [Int: (String) -> Void] = [:]
    private var nextCall = 1
    private static let maxBytes = 20_000_000

    init(packageID: String, onLog: @escaping (String, String) -> Void) throws {
        guard let context = JSContext(),
              let file = Bundle.main.url(forResource: "engine", withExtension: "js") else {
            throw EngineError("The engine could not be started")
        }
        self.context = context
        self.storageKey = "package-storage." + packageID
        self.onLog = onLog
        super.init()
        let config = URLSessionConfiguration.ephemeral
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let script = try String(contentsOf: file, encoding: .utf8)
        queue.sync {
            context.exceptionHandler = { _, error in onLog("error", error?.toString() ?? "unknown JavaScript error") }
            installHost()
            context.evaluateScript(script, withSourceURL: file)
        }
    }

    /// Call when the package is no longer used; URLSession keeps its delegate alive until then.
    func close() { session.invalidateAndCancel() }

    func call<Input: Encodable, Output: Decodable>(_ method: String, _ input: Input, as type: Output.Type, part: ((String) -> Void)? = nil) async throws -> Output {
        let json = String(decoding: try JSONEncoder().encode(input), as: UTF8.self)
        let answer: String = try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                let id = nextCall
                nextCall += 1
                guard let engine = engineObject() else {
                    continuation.resume(throwing: EngineError("The engine did not start"))
                    return
                }
                waiting[id] = continuation
                parts[id] = part
                engine.invokeMethod("call", withArguments: [id, method, json])
            }
        }
        return try JSONDecoder().decode(Output.self, from: Data(answer.utf8))
    }

    private func engineObject() -> JSValue? {
        guard let value = context.objectForKeyedSubscript("PackageEngine"), value.isObject else { return nil }
        return value
    }

    // Everything below runs on `queue`.
    private func installHost() {
        guard let host = JSValue(newObjectIn: context) else { return }

        let log: @convention(block) (String, String) -> Void = { [onLog] level, text in onLog(level, text) }
        let timer: @convention(block) (Int, Double) -> Void = { [weak self] id, ms in
            self?.queue.asyncAfter(deadline: .now() + ms / 1000) { [weak self] in
                _ = self?.engineObject()?.invokeMethod("fireTimer", withArguments: [id])
            }
        }
        let http: @convention(block) (Int, String) -> Void = { [weak self] id, json in self?.request(id, json) }
        let done: @convention(block) (Int, Bool, String) -> Void = { [weak self] id, ok, value in
            self?.parts[id] = nil
            guard let continuation = self?.waiting.removeValue(forKey: id) else { return }
            if ok { continuation.resume(returning: value) } else { continuation.resume(throwing: EngineError(value)) }
        }
        let part: @convention(block) (Int, String) -> Void = { [weak self] id, json in self?.parts[id]?(json) }
        let key = storageKey
        func values() -> [String: String] { UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:] }
        let get: @convention(block) (String) -> String? = { values()[$0] }
        let set: @convention(block) (String, String) -> Void = { name, value in
            var all = values()
            all[name] = value
            UserDefaults.standard.set(all, forKey: key)
        }
        let remove: @convention(block) (String) -> Void = { name in
            var all = values()
            all.removeValue(forKey: name)
            UserDefaults.standard.set(all, forKey: key)
        }
        let clear: @convention(block) () -> Void = { UserDefaults.standard.removeObject(forKey: key) }

        host.setObject(log, forKeyedSubscript: "log" as NSString)
        host.setObject(timer, forKeyedSubscript: "timer" as NSString)
        host.setObject(http, forKeyedSubscript: "http" as NSString)
        host.setObject(done, forKeyedSubscript: "done" as NSString)
        host.setObject(part, forKeyedSubscript: "part" as NSString)
        host.setObject(get, forKeyedSubscript: "storageGet" as NSString)
        host.setObject(set, forKeyedSubscript: "storageSet" as NSString)
        host.setObject(remove, forKeyedSubscript: "storageRemove" as NSString)
        host.setObject(clear, forKeyedSubscript: "storageClear" as NSString)
        context.setObject(host, forKeyedSubscript: "__host" as NSString)
    }

    private func request(_ id: Int, _ json: String) {
        guard let info = try? JSONDecoder().decode(HTTPRequest.self, from: Data(json.utf8)),
              let url = Web.url(info.url) else {
            queue.async { [weak self] in self?.finish(id, ["error": "Invalid address"]) }
            return
        }
        var request = URLRequest(url: url, timeoutInterval: info.timeout / 1000)
        request.httpMethod = info.method
        for (name, value) in info.headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body = info.body, info.method != "GET", info.method != "HEAD" { request.httpBody = Data(body.utf8) }

        let task = session.dataTask(with: request) { [weak self] data, response, error in
            var answer: [String: Any] = [:]
            if let error {
                answer["error"] = error.localizedDescription
                answer["timeout"] = (error as? URLError)?.code == .timedOut
            } else if let response = response as? HTTPURLResponse {
                let data = data ?? Data()
                if data.count > Self.maxBytes {
                    answer["error"] = "The response is too large"
                } else {
                    var headers: [String: String] = [:]
                    for (name, value) in response.allHeaderFields { headers["\(name)"] = "\(value)" }
                    answer["status"] = response.statusCode
                    answer["headers"] = headers
                    answer["url"] = response.url?.absoluteString ?? info.url
                    if info.binary {
                        answer["base64"] = data.base64EncodedString()
                    } else {
                        answer["body"] = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
                    }
                }
            } else {
                answer["error"] = "No response"
            }
            self?.queue.async { [weak self] in self?.finish(id, answer) }
        }
        if !info.followRedirects { task.taskDescription = "no-redirect" }
        task.resume()
    }

    private func finish(_ id: Int, _ answer: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: answer) else { return }
        engineObject()?.invokeMethod("finishHttp", withArguments: [id, String(decoding: data, as: UTF8.self)])
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard task.taskDescription != "no-redirect" else { return completionHandler(nil) }
        var request = request
        if request.url?.host != response.url?.host {
            // Keys a package added must not follow along to another site.
            for name in (request.allHTTPHeaderFields ?? [:]).keys where !["accept", "accept-language", "user-agent", "content-type"].contains(name.lowercased()) {
                request.setValue(nil, forHTTPHeaderField: name)
            }
        }
        completionHandler(request)
    }
}
