import Foundation

struct EngineError: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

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

    var id: String { provider + url }
    var cachedOn: [Service] { cached ?? [] }
    var isReady: Bool { kind != "magnet" || !cachedOn.isEmpty }
    /// Average speed the connection needs, from size and running time.
    func bitrate(minutes: Int?) -> Double? {
        guard let size, let minutes, minutes > 0 else { return nil }
        return size * 8 / Double(minutes * 60) / 1_000_000
    }
    var hash: String? { kind == "magnet" ? Magnet.hash(url) : nil }
    var release: Release { ReleaseCache.read(name, quality) }
}

/// What one origin answered, shown to the person when sources are missing.
struct Answer: Identifiable, Equatable { var id: String { name }; var name: String; var count: Int; var error: String? }
