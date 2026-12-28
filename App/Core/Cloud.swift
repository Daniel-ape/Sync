import Foundation

struct CloudItem: Identifiable, Equatable { var id: String; var name: String; var size: Double?; var ready: Bool; var link: String?; var date: Date? = nil }
struct CloudFile: Identifiable, Equatable { var id: String; var name: String; var size: Double? }

extension CloudItem {
    /// Some services send a date as text, others as seconds.
    static func when(_ j: JSON) -> Date? {
        if let seconds = j.double, seconds > 0 { return Date(timeIntervalSince1970: seconds) }
        return j.string.flatMap(Catalog.date)
    }
}

/// What already lies in the person's own debrid account.
extension Debrid {
    func cloud() async throws -> [CloudItem] {
        switch service {
        case .realDebrid:
            return try await call("GET", "https://api.real-debrid.com/rest/1.0/torrents?limit=100").array.compactMap { t in
                t["id"].string.map { CloudItem(id: $0, name: t["filename"].string ?? $0, size: t["bytes"].double, ready: t["status"].string == "downloaded", date: CloudItem.when(t["added"])) }
            }
        case .premiumize:
            return try await call("GET", "https://www.premiumize.me/api/folder/list")["content"].array.compactMap { f in
                guard let id = f["id"].string, let name = f["name"].string, f["type"].string == "folder" || FilePicker.isVideo(name) else { return nil }
                return CloudItem(id: id, name: name, size: f["size"].double, ready: true, link: f["type"].string == "folder" ? nil : f["link"].string, date: CloudItem.when(f["created_at"]))
            }
        case .allDebrid:
            return try await call("POST", "https://api.alldebrid.com/v4.1/magnet/status")["data"]["magnets"].array.compactMap { m in
                m["id"].string.map { CloudItem(id: $0, name: m["filename"].string ?? $0, size: m["size"].double, ready: m["statusCode"].int == 4, date: CloudItem.when(m["uploadDate"])) }
            }
        case .torBox:
            return try await call("GET", "https://api.torbox.app/v1/api/torrents/mylist?bypass_cache=true")["data"].array.compactMap { t in
                t["id"].string.map { CloudItem(id: $0, name: t["name"].string ?? $0, size: t["size"].double, ready: t["download_present"].bool, date: CloudItem.when(t["created_at"])) }
            }
        }
    }

    func files(_ item: CloudItem) async throws -> [CloudFile] {
        if let link = item.link { return [CloudFile(id: link, name: item.name, size: item.size)] }
        var all: [CloudFile] = []
        switch service {
        case .realDebrid:
            let info = try await call("GET", "https://api.real-debrid.com/rest/1.0/torrents/info/" + item.id)
            let chosen = info["files"].array.filter { $0["selected"].int == 1 }, links = info["links"].strings
            // Links follow the chosen files in order, unless Real-Debrid packed them together.
            guard chosen.count == links.count else { return links.enumerated().map { CloudFile(id: $0.element, name: "\(item.name) (\($0.offset + 1))", size: nil) } }
            all = zip(chosen, links).map { CloudFile(id: $1, name: $0["path"].string ?? item.name, size: $0["bytes"].double) }
        case .premiumize:
            all = try await call("GET", "https://www.premiumize.me/api/folder/list?id=" + HTTP.encode(item.id))["content"].array.compactMap { f in
                f["link"].string.map { CloudFile(id: $0, name: f["name"].string ?? "", size: f["size"].double) }
            }
        case .allDebrid:
            all = try await allDebridFiles(item.id).map { CloudFile(id: $0.id, name: $0.path, size: $0.size) }
        case .torBox:
            all = try await call("GET", "https://api.torbox.app/v1/api/torrents/mylist?bypass_cache=true&id=" + item.id)["data"]["files"].array.compactMap { f in
                f["id"].string.map { CloudFile(id: $0, name: f["name"].string ?? "", size: f["size"].double) }
            }
        }
        return all.filter { FilePicker.isVideo($0.name) }
            .map { CloudFile(id: $0.id, name: ($0.name as NSString).lastPathComponent, size: $0.size) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func stream(_ file: CloudFile, in item: CloudItem) async throws -> Stream {
        switch service {
        case .premiumize: return Stream(url: file.id, name: file.name)
        case .torBox: return Stream(url: try await torBoxLink(item.id, file.id), name: file.name)
        case .realDebrid, .allDebrid: return try await hoster(Source(provider: service.name, url: file.id, name: file.name, kind: "hoster"))
        }
    }
}
