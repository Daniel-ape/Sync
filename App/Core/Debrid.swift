import Foundation

enum Service: String, Codable, CaseIterable, Identifiable {
    case realDebrid, premiumize, allDebrid, torBox
    var id: String { rawValue }
    var name: String { ["realDebrid": "Real-Debrid", "premiumize": "Premiumize", "allDebrid": "AllDebrid", "torBox": "TorBox"][rawValue]! }
    var short: String { ["realDebrid": "RD", "premiumize": "PM", "allDebrid": "AD", "torBox": "TB"][rawValue]! }
    var keyPage: String {
        ["realDebrid": "https://real-debrid.com/apitoken", "premiumize": "https://www.premiumize.me/account",
         "allDebrid": "https://alldebrid.com/apikeys/", "torBox": "https://torbox.app/settings"][rawValue]!
    }
    /// Only these two can tell in advance what is ready to stream.
    var canCheckCache: Bool { self == .premiumize || self == .torBox }
}

struct Stream: Equatable, Identifiable {
    var url: String
    var name: String
    var headers: [String: String]? = nil
    var id: String { url }
}

struct NotCached: LocalizedError {
    var service: Service
    var errorDescription: String? { "This file is not ready on \(service.name). Pick another source or add it to your cloud." }
}

/// TorBox answers 404 both for an empty list and for a file that was added a moment ago.
struct NotFound: LocalizedError {
    var detail: String?
    var errorDescription: String? { "TorBox can't find the file right now. Try again in a moment or pick another source." + (detail.map { " (\($0))" } ?? "") }
}

struct Debrid {
    var service: Service
    var key: String
    var http = HTTP.live
    var pause: (Double) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }

    private var auth: [String: String] { ["Authorization": "Bearer " + key] }

    func call(_ method: String, _ url: String, _ body: HTTP.Body = .none) async throws -> JSON {
        let (json, status) = try await http.request(method, url, headers: auth, body: body)
        if status == 401 || status == 403 { throw EngineError("\(service.name) did not accept the key, or there is no active subscription") }
        if status == 429 { throw EngineError("Too many requests to \(service.name). Wait a moment.") }
        switch service {
        case .realDebrid:
            if status >= 400 { throw EngineError("Real-Debrid: " + (json["error"].string ?? "error \(status)")) }
        case .premiumize:
            if json["status"].string == "error" { throw EngineError("Premiumize: " + (json["message"].string ?? "unknown error")) }
        case .allDebrid:
            if json["status"].string == "error" { throw EngineError("AllDebrid: " + (json["error"]["message"].string ?? "unknown error")) }
        case .torBox:
            if status == 404 && json["error"].string == "DOWNLOAD_NOT_CACHED" { throw NotCached(service: .torBox) }
            if json["error"].string == "ITEM_NOT_FOUND" || status == 404 { throw NotFound(detail: json["detail"].string ?? json["error"].string) }
            if json["success"].raw != nil && !json["success"].bool { throw EngineError("TorBox: " + (json["detail"].string ?? json["error"].string ?? "unknown error")) }
        }
        if status >= 400 { throw EngineError("\(service.name) answered with error \(status)") }
        return json
    }

    /// Verifies the key and returns a line about the account.
    func account() async throws -> String {
        func until(_ seconds: Double?) -> String {
            guard let seconds, seconds > 0 else { return "no active subscription" }
            let days = Int((seconds - Date().timeIntervalSince1970) / 86_400)
            return days > 0 ? "\(days) days left" : "subscription has expired"
        }
        switch service {
        case .realDebrid:
            let u = try await call("GET", "https://api.real-debrid.com/rest/1.0/user")
            let left = u["premium"].double ?? 0
            return "\(u["username"].string ?? "Connected") · " + (left > 0 ? "\(Int(left / 86_400)) days left" : "no active subscription")
        case .premiumize:
            let u = try await call("GET", "https://www.premiumize.me/api/account/info")
            return "Customer \(u["customer_id"].string ?? "") · " + until(u["premium_until"].double)
        case .allDebrid:
            let u = try await call("GET", "https://api.alldebrid.com/v4/user")["data"]["user"]
            return "\(u["username"].string ?? "Connected") · " + until(u["premiumUntil"].double)
        case .torBox:
            let u = try await call("GET", "https://api.torbox.app/v1/api/user/me")["data"]
            let end = u["premium_expires_at"].string.flatMap(Catalog.date)?.timeIntervalSince1970
            return "\(u["email"].string ?? "Connected") · " + until(end)
        }
    }

    /// Hashes that can be streamed at once.
    func cached(_ hashes: [String]) async throws -> Set<String> {
        guard service.canCheckCache, !hashes.isEmpty else { return [] }
        let parts = stride(from: 0, to: hashes.count, by: 80).map { Array(hashes[$0..<min($0 + 80, hashes.count)]) }
        return try await withThrowingTaskGroup(of: Set<String>.self) { group in
            for part in parts { group.addTask { try await cachedPart(part) } }
            return try await group.reduce(into: Set<String>()) { $0.formUnion($1) }
        }
    }

    private func cachedPart(_ part: [String]) async throws -> Set<String> {
        if service == .premiumize {
            let r = try await call("POST", "https://www.premiumize.me/api/cache/check", .form(part.map { ("items[]", $0) }))["response"].array
            return Set(zip(part, r).filter { $0.1.bool }.map(\.0))
        }
        let r = try await torBox("checkcached?format=object&hash=" + part.joined(separator: ","), empty: true)["data"]
        return Set(r.keys.map { $0.lowercased() })
    }

    /// Turns a source into an address the player can open.
    func stream(_ source: Source, _ target: Target) async throws -> Stream {
        source.kind == "magnet" ? try await torrent(source, target) : try await hoster(source)
    }

    private func choose(_ files: [TorrentFile], _ source: Source, _ target: Target) throws -> TorrentFile {
        guard let file = FilePicker.pick(files, season: target.episode?.season, episode: target.episode?.number, hint: source.fileName) else {
            throw EngineError(target.episode == nil ? "This source has no video" : "The episode is not in this source")
        }
        return file
    }

    private func torrent(_ source: Source, _ target: Target) async throws -> Stream {
        switch service {
        case .realDebrid:
            let base = "https://api.real-debrid.com/rest/1.0/"
            guard let id = try await call("POST", base + "torrents/addMagnet", .form([("magnet", source.url)]))["id"].string else { throw EngineError("Real-Debrid did not accept the link") }
            do {
                var info = try await call("GET", base + "torrents/info/" + id)
                for _ in 0..<4 where info["status"].string == "magnet_conversion" {
                    try await pause(1)
                    info = try await call("GET", base + "torrents/info/" + id)
                }
                guard info["status"].string != "magnet_conversion" else { throw NotCached(service: service) }
                let file = try choose(info["files"].array.map { TorrentFile(id: $0["id"].string ?? "", path: $0["path"].string ?? "", size: $0["bytes"].double ?? 0) }, source, target)
                _ = try await call("POST", base + "torrents/selectFiles/" + id, .form([("files", file.id)]))
                for attempt in 0..<4 {
                    info = try await call("GET", base + "torrents/info/" + id)
                    if info["status"].string == "downloaded" { break }
                    if attempt < 3 { try await pause(1) }
                }
                guard info["status"].string == "downloaded", let link = info["links"][0].string else { throw NotCached(service: service) }
                let r = try await call("POST", base + "unrestrict/link", .form([("link", link)]))
                guard let url = r["download"].string else { throw EngineError("Real-Debrid gave no link") }
                return Stream(url: url, name: r["filename"].string ?? file.path)
            } catch {
                // This entry was created just above, so removing it never touches older downloads.
                _ = try? await call("DELETE", base + "torrents/delete/" + id)
                throw error
            }
        case .premiumize:
            let r: JSON
            do { r = try await call("POST", "https://www.premiumize.me/api/transfer/directdl", .form([("src", source.url)])) }
            catch let e as EngineError where e.message.localizedCaseInsensitiveContains("not cached") || e.message.localizedCaseInsensitiveContains("not found") { throw NotCached(service: service) }
            let content = r["content"].array
            let file = try choose(content.enumerated().map { TorrentFile(id: "\($0.offset)", path: $0.element["path"].string ?? "", size: $0.element["size"].double ?? 0) }, source, target)
            guard let url = content[Int(file.id) ?? 0]["link"].string else { throw EngineError("Premiumize gave no link") }
            return Stream(url: url, name: file.path)
        case .allDebrid:
            let base = "https://api.alldebrid.com/"
            let before = Set(try await call("POST", base + "v4.1/magnet/status")["data"]["magnets"].array.compactMap { $0["id"].string })
            let m = try await call("POST", base + "v4/magnet/upload", .form([("magnets[]", source.url)]))["data"]["magnets"][0]
            if let message = m["error"]["message"].string { throw EngineError("AllDebrid: " + message) }
            guard let id = m["id"].string else { throw EngineError("AllDebrid did not accept the link") }
            guard m["ready"].bool else {
                if !before.contains(id) { _ = try? await call("POST", base + "v4/magnet/delete", .form([("id", id)])) }
                throw NotCached(service: service)
            }
            let files = try await allDebridFiles(id)
            let file = try choose(files, source, target)
            return try await unlock(file.id)
        case .torBox:
            let base = "https://api.torbox.app/v1/api/torrents/"
            let made = try await call("POST", base + "createtorrent", .multipart([("magnet", source.url), ("add_only_if_cached", "true")]))
            guard let id = made["data"]["torrent_id"].string else { throw NotCached(service: service) }
            var info = JSON(nil)
            for attempt in 0..<6 {
                info = try await torBox("mylist?bypass_cache=true&id=" + id, empty: true)["data"]
                if !info["files"].array.isEmpty { break }
                if attempt < 5 { try await pause(1) }
            }
            guard !info["files"].array.isEmpty else { throw NotCached(service: service) }
            let file = try choose(info["files"].array.map { TorrentFile(id: $0["id"].string ?? "", path: $0["name"].string ?? "", size: $0["size"].double ?? 0) }, source, target)
            return Stream(url: try await torBoxLink(id, file.id), name: file.path)
        }
    }

    /// A TorBox request where "nothing found" is an answer and not a failure.
    func torBox(_ path: String, empty: Bool) async throws -> JSON {
        do { return try await call("GET", "https://api.torbox.app/v1/api/torrents/" + path) }
        catch is NotFound where empty { return JSON(nil) }
    }

    func torBoxLink(_ torrent: String, _ file: String) async throws -> String {
        let path = "https://api.torbox.app/v1/api/torrents/requestdl?" + HTTP.query([("token", key), ("torrent_id", torrent), ("file_id", file)])
        var link = JSON(nil)
        // A file that was just added can be missing for a few seconds.
        for attempt in 0..<4 {
            do { link = try await call("GET", path); break }
            catch let error as NotFound { if attempt == 3 { throw error } }
            try await pause(Double(attempt + 1))
        }
        guard let url = link["data"].string else { throw EngineError("TorBox gave no link") }
        return url
    }

    func allDebridFiles(_ id: String) async throws -> [TorrentFile] {
        let tree = try await call("POST", "https://api.alldebrid.com/v4/magnet/files", .form([("id[]", id)]))["data"]["magnets"][0]["files"].array
        var files: [TorrentFile] = []
        func walk(_ list: [JSON], _ folder: String) {
            for f in list {
                let path = folder + (f["n"].string ?? "")
                if let link = f["l"].string { files.append(TorrentFile(id: link, path: path, size: f["s"].double ?? 0)) }
                walk(f["e"].array, path + "/")
            }
        }
        walk(tree, "")
        return files
    }

    private func unlock(_ link: String) async throws -> Stream {
        let r = try await call("POST", "https://api.alldebrid.com/v4/link/unlock", .form([("link", link)]))["data"]
        guard let url = r["link"].string else { throw EngineError("AllDebrid needs more time for this link. Try again in a moment.") }
        return Stream(url: url, name: r["filename"].string ?? link)
    }

    func hoster(_ source: Source) async throws -> Stream {
        switch service {
        case .realDebrid:
            let r = try await call("POST", "https://api.real-debrid.com/rest/1.0/unrestrict/link", .form([("link", source.url)]))
            guard let url = r["download"].string else { throw EngineError("Real-Debrid does not support this link") }
            return Stream(url: url, name: r["filename"].string ?? source.name)
        case .premiumize:
            let r = try await call("POST", "https://www.premiumize.me/api/transfer/directdl", .form([("src", source.url)]))
            guard let url = r["location"].string ?? r["content"][0]["link"].string else { throw EngineError("Premiumize does not support this link") }
            return Stream(url: url, name: r["filename"].string ?? source.name)
        case .allDebrid: return try await unlock(source.url)
        case .torBox: throw EngineError("TorBox can't open this kind of link directly")
        }
    }

    /// Starts a normal download in the person's own cloud, for sources that are not ready yet.
    func addToCloud(_ source: Source) async throws {
        switch service {
        case .realDebrid:
            let base = "https://api.real-debrid.com/rest/1.0/torrents/"
            guard let id = try await call("POST", base + "addMagnet", .form([("magnet", source.url)]))["id"].string else { throw EngineError("Real-Debrid did not accept the link") }
            for attempt in 0..<6 {
                if try await call("GET", base + "info/" + id)["status"].string == "waiting_files_selection" { break }
                if attempt < 5 { try await pause(1) }
            }
            _ = try await call("POST", base + "selectFiles/" + id, .form([("files", "all")]))
        case .premiumize: _ = try await call("POST", "https://www.premiumize.me/api/transfer/create", .form([("src", source.url)]))
        case .allDebrid:
            let m = try await call("POST", "https://api.alldebrid.com/v4/magnet/upload", .form([("magnets[]", source.url)]))["data"]["magnets"][0]
            if let message = m["error"]["message"].string { throw EngineError("AllDebrid: " + message) }
        case .torBox: _ = try await call("POST", "https://api.torbox.app/v1/api/torrents/createtorrent", .multipart([("magnet", source.url)]))
        }
    }
}
