import Foundation

struct Addon: Codable, Identifiable, Equatable {
    var id: String { base }
    var base: String
    var name: String
    var streams: Bool
    var subtitles: Bool
    var enabled = true
}

struct Subtitle: Identifiable, Equatable {
    var url: String
    var lang: String
    var name: String
    var id: String { url }
}

/// Add-ons that follow Stremio's open protocol.
struct AddonClient {
    var http = HTTP.live
    static let openSubtitles = "https://opensubtitles-v3.strem.io"

    static func manifest(_ link: String) -> String {
        var address = link.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "stremio://", with: "https://")
        if !address.contains("://") { address = "https://" + address }
        if !address.hasSuffix("/manifest.json") { address = (address.hasSuffix("/") ? String(address.dropLast()) : address) + "/manifest.json" }
        return address
    }

    func load(_ link: String) async throws -> Addon {
        let address = AddonClient.manifest(link)
        let (m, status) = try await http.request("GET", address)
        guard status == 200, let name = m["name"].string else { throw EngineError("This link is not a Stremio addon") }
        let resources = m["resources"].array.compactMap { $0.string ?? $0["name"].string }
        let addon = Addon(base: String(address.dropLast("/manifest.json".count)), name: name, streams: resources.contains("stream"), subtitles: resources.contains("subtitles"))
        guard addon.streams || addon.subtitles else { throw EngineError("This addon has neither sources nor subtitles") }
        return addon
    }

    private func path(_ target: Target) -> String { "\(target.title.kind.rawValue)/\(HTTP.encode(target.id).replacingOccurrences(of: "%3A", with: ":")).json" }

    func sources(_ addon: Addon, _ target: Target) async throws -> [Source] {
        let (json, status) = try await http.request("GET", "\(addon.base)/stream/\(path(target))", wait: 15)
        guard status == 200 else { throw EngineError("error \(status)") }
        return json["streams"].array.compactMap { s in
            let text = [s["name"].string, s["title"].string ?? s["description"].string].compactMap { $0 }.joined(separator: "\n")
            let file = s["behaviorHints"]["filename"].string
            let name = file ?? (s["title"].string ?? s["description"].string ?? s["name"].string)?.split(separator: "\n").first.map(String.init) ?? addon.name
            var url = s["url"].string, kind = "direct"
            if url == nil, let hash = s["infoHash"].string {
                url = "magnet:?xt=urn:btih:\(hash)&dn=\(HTTP.encode(name))" + s["sources"].strings.filter { $0.hasPrefix("tracker:") }.map { "&tr=" + HTTP.encode(String($0.dropFirst(8))) }.joined()
                kind = "magnet"
            }
            guard let url else { return nil }
            var source = Source(provider: addon.name, url: url, name: name, kind: kind)
            source.fileName = file
            source.info = text
            source.size = s["behaviorHints"]["videoSize"].double ?? AddonClient.size(text)
            source.seeders = AddonClient.seeders(text)
            source.headers = s["behaviorHints"]["proxyHeaders"]["request"].stringMap
            let q = Release(text)
            if q.height > 0 { source.quality = q.label }
            return source
        }
    }

    static func size(_ text: String) -> Double? {
        // "1.5 GB", "1,5 GB" and "700MiB" all occur.
        guard let r = text.range(of: "\\d+([.,]\\d+)?\\s*(TB|GB|MB|TiB|GiB|MiB)\\b", options: [.regularExpression, .caseInsensitive]) else { return nil }
        let part = text[r].uppercased().replacingOccurrences(of: ",", with: ".")
        guard let n = Double(part.filter { $0.isNumber || $0 == "." }) else { return nil }
        return n * (part.contains("T") ? 1_099_511_627_776 : part.contains("G") ? 1_073_741_824 : 1_048_576)
    }
    static func seeders(_ text: String) -> Int? {
        guard let r = text.range(of: "👤\\s*\\d+", options: .regularExpression) else { return nil }
        return Int(text[r].filter(\.isNumber))
    }

    func subtitles(_ base: String, _ target: Target) async throws -> [Subtitle] {
        let (json, _) = try await http.request("GET", "\(base)/subtitles/\(path(target))")
        return json["subtitles"].array.compactMap { s in
            guard let url = s["url"].string, let lang = s["lang"].string else { return nil }
            return Subtitle(url: url, lang: lang, name: s["movieReleaseName"].string ?? s["subtitleFileName"].string ?? lang)
        }
    }
}
