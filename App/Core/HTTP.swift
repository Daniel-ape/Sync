import Foundation

/// Tolerant JSON reading: services mix numbers and strings freely.
struct JSON {
    let raw: Any?
    init(_ raw: Any?) { self.raw = raw is NSNull ? nil : raw }
    init(data: Data) { self.init(try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) }
    subscript(_ key: String) -> JSON { JSON((raw as? [String: Any])?[key]) }
    subscript(_ index: Int) -> JSON {
        guard let list = raw as? [Any], list.indices.contains(index) else { return JSON(nil) }
        return JSON(list[index])
    }
    var array: [JSON] { (raw as? [Any])?.map { JSON($0) } ?? [] }
    var keys: [String] { (raw as? [String: Any]).map { Array($0.keys) } ?? [] }
    var string: String? {
        if let s = raw as? String { return s.isEmpty ? nil : s }
        if let n = raw as? NSNumber { return n.stringValue }
        return nil
    }
    var double: Double? { (raw as? NSNumber)?.doubleValue ?? (raw as? String).flatMap { Double($0) } }
    var int: Int? { double.flatMap { $0.isFinite && abs($0) < 9e15 ? Int($0) : nil } }
    var bool: Bool { (raw as? Bool) ?? ((raw as? NSNumber)?.boolValue ?? false) }
    var strings: [String] { array.compactMap(\.string) }
    var stringMap: [String: String]? {
        guard let map = raw as? [String: Any] else { return nil }
        return map.compactMapValues { JSON($0).string }
    }
}

enum Web {
    static func url(_ text: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.insert(charactersIn: "%#")
        guard let url = URL(string: text) ?? text.addingPercentEncoding(withAllowedCharacters: allowed).flatMap({ URL(string: $0) }),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }
        return url
    }
}

/// All network calls in the core go through `send`, so the tests can replace it.
struct HTTP {
    var send: (URLRequest) async throws -> (Data, Int)

    static let live = HTTP { request in
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let error as URLError where error.code != .cancelled {
            throw EngineError(error.code == .notConnectedToInternet ? "No internet connection" : "The server is not responding (\(request.url?.host ?? ""))")
        }
    }

    enum Body { case none, form([(String, String)]), json([String: Any]), multipart([(String, String)]) }

    static func encode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    static func query(_ items: [(String, String)]) -> String {
        items.map { encode($0.0).replacingOccurrences(of: "%5B%5D", with: "[]") + "=" + encode($0.1) }.joined(separator: "&")
    }

    func request(_ method: String = "GET", _ address: String, headers: [String: String] = [:], body: Body = .none, wait: Double = 25) async throws -> (JSON, Int) {
        guard let url = Web.url(address) else { throw EngineError("Invalid address") }
        var request = URLRequest(url: url, timeoutInterval: wait)
        request.httpMethod = method
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        switch body {
        case .none: break
        case .form(let items):
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(HTTP.query(items).utf8)
        case .json(let object):
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: object)
        case .multipart(let items):
            let mark = "spola-" + UUID().uuidString
            request.setValue("multipart/form-data; boundary=" + mark, forHTTPHeaderField: "Content-Type")
            let parts = items.map { "--\(mark)\r\nContent-Disposition: form-data; name=\"\($0.0)\"\r\n\r\n\($0.1)\r\n" }
            request.httpBody = Data((parts.joined() + "--\(mark)--\r\n").utf8)
        }
        let (data, status) = try await send(request)
        return (JSON(data: data), status)
    }
}
