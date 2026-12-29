import Foundation

struct EngineError: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct PackageAccount: Codable, Equatable, Identifiable {
    struct Inject: Codable, Equatable { var headers: [String: String]; var query: [String: String] }
    var alias: String
    var name: String
    var website: String
    var type: String
    var allowedDomains: [String]
    var inject: Inject
    var id: String { alias }
}

struct InstalledPackage: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var type: String
    var version: Int
    var source: String
    var enabled: Bool
    var accounts: [PackageAccount]
    var providers: [String] = []
    /// Optional, so packages saved by older versions still load.
    var needsAppToken: Bool?
}

struct VendorEntry: Codable, Identifiable {
    var manifest: String
    var description: String
    var id: String { manifest }
}

struct Classified: Codable {
    var kind: String
    var name: String?
    var id: String?
    var version: Int?
    var type: String?
    var url: String?
    var accounts: [PackageAccount]?
    var packages: [VendorEntry]?
}

struct ProviderIds: Codable, Hashable { var imdb: String?; var tmdb: String?; var tvdb: String? }

struct SearchRequest: Codable {
    var type: String
    var title: String
    var year: Int?
    var ids: ProviderIds?
    var showIds: ProviderIds?
    var season: Int?
    var episode: Int?
    var episodeTitle: String?
}

struct AccountSecret: Codable {
    var token: String?
    var username: String?
    var password: String?
}

struct AccountInput: Codable {
    var token: String?
    var username: String?
    var password: String?
    var allowedDomains: [String]
    var inject: PackageAccount.Inject
}

struct LoadRequest: Codable { var type: String; var text: String; var accounts: [String: AccountInput] }
struct TextRequest: Codable { var text: String }
struct LoadResult: Codable { var providers: [String]; var needsAppToken: Bool? }

struct Source: Codable, Identifiable, Equatable {
    var provider: String
    var url: String
    var name: String
    var kind: String
    var quality: String?
    var size: Double?
    var seeders: Int?
    var host: String?
    var headers: [String: String]?
    var fileName: String?
    var cached: [Service]?
    /// Everything the addon wrote about the file.
    var info: String?

    var id: String { provider + url }
    var cachedOn: [Service] { cached ?? [] }
    var isReady: Bool { kind != "magnet" || !cachedOn.isEmpty }
    /// Average speed the connection needs, from size and running time.
    func bitrate(minutes: Int?) -> Double? {
        guard let size, let minutes, minutes > 0 else { return nil }
        return size * 8 / Double(minutes * 60) / 1_000_000
    }
    var fileType: String? {
        let end = ((fileName ?? name) as NSString).pathExtension.lowercased()
        return FilePicker.video.contains(end) ? end.uppercased() : nil
    }
    var hash: String? { kind == "magnet" ? Magnet.hash(url) : nil }
    var release: Release { ReleaseCache.read(name, quality) }
}

struct ProviderReport: Codable {
    var provider: String
    var ms: Int
    var dropped: Int
    var sources: [Source]
    var error: String?
}

/// What one origin answered, shown to the person when sources are missing.
struct Answer: Identifiable, Equatable { var id: String { name }; var name: String; var count: Int; var error: String? }

struct SearchResult: Codable { var reports: [ProviderReport] }

struct LogLine: Identifiable {
    let id = UUID()
    let time = Date()
    var level: String
    var text: String
}
