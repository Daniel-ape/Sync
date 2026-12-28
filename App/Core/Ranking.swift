import Foundation

/// What a release name says about the file.
struct Release: Equatable {
    var height: Int
    var hdr: Bool
    var dolbyVision: Bool
    var hevc: Bool
    var remux: Bool
    var cam: Bool
    var tags: [String]

    init(_ name: String, quality: String? = nil) {
        func has(_ pattern: String) -> Bool { name.range(of: "(?<![a-zA-Z0-9])(?:\(pattern))(?![a-zA-Z0-9])", options: [.regularExpression, .caseInsensitive]) != nil }
        let q = (quality ?? "").lowercased()
        if has("2160p|4k|uhd") || q == "4k" || q == "2160p" { height = 2160 }
        else if has("1080[pi]") || q == "1080p" { height = 1080 }
        else if has("720p") || q == "720p" { height = 720 }
        else if has("480p|576p|dvdrip|sd") || q == "480p" || q == "576p" { height = 480 }
        else { height = 0 }
        dolbyVision = has("dv|dovi|dolby[ .]?vision")
        hdr = has("hdr|hdr10|hdr10plus|hdr10\\+|hlg") || name.localizedCaseInsensitiveContains("HDR10+")
        hevc = has("x265|h[ .]?265|hevc")
        remux = has("remux")
        cam = has("cam|camrip|hdcam|ts|hdts|telesync|telecine|hdtc|scr|screener")
        var t: [String] = []
        if dolbyVision { t.append("Dolby Vision") }
        if hdr { t.append("HDR") }
        if remux { t.append("Remux") } else if has("blu-?ray|bdrip|brrip") { t.append("BluRay") } else if has("web-?dl|web-?rip|web") { t.append("WEB") }
        if has("atmos") { t.append("Atmos") }
        if has("truehd") { t.append("TrueHD") } else if has("dts(-?hd)?([ .]?ma)?|dts-?x") { t.append("DTS") } else if has("ddp?\\+?[ .]?[57][ .]1|e-?ac-?3") { t.append("Dolby 5.1") }
        if hevc { t.append("HEVC") }
        if cam { t.append("Biokopia") }
        tags = t
    }
    var label: String { height == 2160 ? "4K" : height > 0 ? "\(height)p" : "–" }
}

struct Preferences: Codable, Equatable {
    var maxHeight = 2160
    var maxGB = 0
    var hideCam = true
    var onlyCached = false
    var autoNext = true
    var subtitleLanguage = "swe"
    var externalPlayer = "none"
}

enum Ranking {
    static func order(_ sources: [Source], _ p: Preferences) -> [Source] {
        visible(sources, p).map { ($0, score($0, p)) }.sorted {
            $0.1 != $1.1 ? $0.1 > $1.1 : ($0.0.size ?? 0) > ($1.0.size ?? 0)
        }.map(\.0)
    }
    static func visible(_ sources: [Source], _ p: Preferences) -> [Source] {
        sources.filter { s in
            if p.hideCam && s.release.cam { return false }
            if p.onlyCached && s.kind == "magnet" && s.cachedOn.isEmpty { return false }
            if p.maxGB > 0, let size = s.size, size > Double(p.maxGB) * 1_073_741_824 { return false }
            return true
        }
    }
    static func score(_ s: Source, _ p: Preferences) -> Int {
        let r = s.release
        // Ready to play beats everything, then the best picture inside the chosen limit.
        var n = s.kind != "magnet" || !s.cachedOn.isEmpty ? 10_000 : 0
        n += r.height <= p.maxHeight ? r.height : -r.height
        if r.hdr || r.dolbyVision { n += 40 }
        if r.remux { n += 20 }
        n += min(s.seeders ?? 0, 100) / 10
        return n
    }
}

/// Picks the right video in a torrent that may hold a whole season, samples and extras.
struct TorrentFile: Equatable { var id: String; var path: String; var size: Double }

enum FilePicker {
    static let video = ["mkv", "mp4", "m4v", "avi", "mov", "ts", "m2ts", "webm", "wmv", "mpg", "mpeg"]

    static func isVideo(_ path: String) -> Bool { video.contains((path as NSString).pathExtension.lowercased()) }

    static func pick(_ files: [TorrentFile], season: Int?, episode: Int?, hint: String? = nil) -> TorrentFile? {
        let name = { (f: TorrentFile) in (f.path as NSString).lastPathComponent }
        let videos = files.filter { isVideo($0.path) && name($0).range(of: "\\bsample\\b", options: [.regularExpression, .caseInsensitive]) == nil }
        if let hint, let exact = videos.first(where: { name($0) == (hint as NSString).lastPathComponent }) { return exact }
        let largest = videos.max { $0.size < $1.size }
        guard let season, let episode else { return largest }
        let matches = videos.filter { isEpisode(name($0), season, episode) }
        if let best = matches.max(by: { $0.size < $1.size }) { return best }
        // One video only: it is the episode. Several and no match: better to stop than play the wrong one.
        return videos.count == 1 ? largest : nil
    }

    static func isEpisode(_ name: String, _ season: Int, _ episode: Int) -> Bool {
        let patterns = ["s0*\(season)[ ._-]*e0*\(episode)(?!\\d)", "s0*\(season)[ ._-]*(?:e\\d+[ ._-]*)+-?e0*\(episode)(?!\\d)", "(?<!\\d)0*\(season)x0*\(episode)(?!\\d)"]
        return patterns.contains { name.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }
}

enum Magnet {
    static func hash(_ link: String) -> String? {
        guard let r = link.range(of: "btih:([a-zA-Z0-9]+)", options: .regularExpression) else { return nil }
        let h = String(link[r].dropFirst(5))
        if h.count == 40 { return h.lowercased() }
        return h.count == 32 ? hex(base32: h) : nil
    }
    static func hex(base32: String) -> String? {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var bits = 0, count = 0, out = ""
        for c in base32.uppercased() {
            guard let v = letters.firstIndex(of: c) else { return nil }
            bits = (bits << 5 | v) & 0xFFFF
            count += 5
            if count >= 8 { count -= 8; out += String(format: "%02x", (bits >> count) & 0xFF) }
        }
        return out
    }
}
