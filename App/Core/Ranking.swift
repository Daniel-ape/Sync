import Foundation

/// Reading a release name takes some twenty text searches, and lists are sorted often. Each name is read once.
enum ReleaseCache {
    private final class Box { let value: Release; init(_ value: Release) { self.value = value } }
    private static let store: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 5000; return c }()
    static func read(_ name: String, _ quality: String?) -> Release {
        let key = "\(quality ?? "")|\(name)" as NSString
        if let old = store.object(forKey: key) { return old.value }
        let new = Release(name, quality: quality)
        store.setObject(Box(new), forKey: key)
        return new
    }
}

/// What a release name says about the file.
struct Release: Equatable {
    var height: Int
    var hdr: Bool
    var dolbyVision: Bool
    var hevc: Bool
    var remux: Bool
    var cam: Bool
    var tags: [String]
    /// Smaller details: edition, colour depth, codec, channels.
    var more: [String]
    /// Who made the file, when the name says so.
    var group: String?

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
        if cam { t.append("Cinema copy") }
        tags = t
        var m: [String] = []
        if has("imax") { m.append("IMAX") }
        if has("extended") { m.append("Extended") } else if has("director'?s[ .]?cut") { m.append("Director's cut") } else if has("unrated") { m.append("Unrated") }
        if has("10[- .]?bit") { m.append("10-bit") }
        if has("av1") { m.append("AV1") } else if has("x264|h[ .]?264|avc") { m.append("H.264") }
        if has("(?:ddp?|dts|truehd|aac|flac|atmos)?[ .]?7[ .]1") { m.append("7.1") } else if !t.contains("Dolby 5.1"), has("(?:ddp?|dts|truehd|aac|flac)?[ .]?5[ .]1") { m.append("5.1") }
        if has("aac(?:2[ .]0)?") { m.append("AAC") }
        if has("60 ?fps") { m.append("60 fps") }
        more = m
        // Names end with -GROUP. Ordinary titles have spaces or dashes too, so only real release names count.
        let line = name.split(separator: "\n").first.map(String.init) ?? name
        let bare = FilePicker.isVideo(line) ? (line as NSString).deletingPathExtension : line
        group = height > 0 && !bare.contains(" ") ? bare.range(of: "-[A-Za-z0-9]{2,14}$", options: .regularExpression).map { String(bare[$0].dropFirst()) } : nil
        if let g = group, ["dl", "rip", "hd", "ma", "x", "ray"].contains(g.lowercased()) { group = nil }
    }

    private static let flags = ["🇸🇪": "Swedish", "🇫🇮": "Finnish", "🇬🇧": "English", "🇺🇸": "English", "🇳🇴": "Norwegian", "🇩🇰": "Danish", "🇩🇪": "German", "🇫🇷": "French", "🇪🇸": "Spanish", "🇲🇽": "Spanish",
                                "🇮🇹": "Italian", "🇵🇹": "Portuguese", "🇧🇷": "Portuguese", "🇷🇺": "Russian", "🇵🇱": "Polish", "🇳🇱": "Dutch", "🇯🇵": "Japanese", "🇰🇷": "Korean", "🇨🇳": "Chinese", "🇮🇳": "Hindi", "🇹🇷": "Turkish", "🇺🇦": "Ukrainian"]
    private static let words = [("swedish|swe", "Swedish"), ("finnish|fin", "Finnish"), ("english|eng", "English"), ("norwegian", "Norwegian"), ("danish", "Danish"), ("nordic", "Nordic"), ("german|ger", "German"),
                                ("french|truefrench|vff", "French"), ("spanish|castellano|latino", "Spanish"), ("italian|ita", "Italian"), ("russian|rus", "Russian"), ("polish", "Polish"), ("hindi", "Hindi"), ("japanese|jpn", "Japanese"), ("korean", "Korean"),
                                ("multi", "Several languages"), ("dual[ .-]?audio", "Two languages")]
    private final class Names { let all: [String]; init(_ all: [String]) { self.all = all } }
    private static let known: NSCache<NSString, Names> = { let c = NSCache<NSString, Names>(); c.countLimit = 3000; return c }()

    /// Languages the text mentions, as flags or as words after the year or the quality. A title such as "The French Dispatch" says nothing about the sound.
    static func languages(_ text: String) -> [String] {
        if let old = known.object(forKey: text as NSString) { return old.all }
        var found: [String] = []
        func add(_ name: String) { if !found.contains(name) { found.append(name) } }
        for c in text { if let name = flags[String(c)] { add(name) } }
        if let start = text.range(of: "(?:19|20)\\d\\d|s\\d\\de\\d\\d|\\d{3,4}p", options: [.regularExpression, .caseInsensitive]) {
            let rest = String(text[start.upperBound...])
            for (word, name) in words where rest.range(of: "(?<![a-zA-Z])(?:\(word))(?![a-zA-Z])", options: [.regularExpression, .caseInsensitive]) != nil { add(name) }
        }
        known.setObject(Names(found), forKey: text as NSString)
        return found
    }
    var label: String { cam ? "CAM" : height == 2160 ? "4K" : height > 0 ? "\(height)p" : "Unknown" }
}

struct Preferences: Codable, Equatable {
    // Sources
    var maxHeight = 2160
    var minHeight = 0
    var maxGB = 0
    var hideCam = true
    var hideHDR = false
    var hideHEVC = false
    var onlyCached = false
    var sortBy = "best"
    // Playback
    var autoPlay = false
    var prefetch = true
    var listOrder = "added"
    var searches: [String] = []
    var autoNext = true
    var skipIntro = false
    var resume = true
    var skip = 10
    var speed = 1.0
    var audioLanguage = ""
    var externalPlayer = "none"
    // Subtitles
    var subtitleLanguage = "swe"
    var autoSubtitles = true
    var subtitleSize = 16
    /// How far up the subtitles are moved, in hundredths of the screen.
    var subtitleLift = 0
    // Look
    var theme = "sync"
    var posterSize = "medium"
    /// "standing" or "lying".
    var posterStyle = "standing"
    /// "portrait", "landscape" or "free".
    var rotation = "portrait"
    var startPage = "home"
    var hiddenRows: [String] = []
    /// The person's own Home. nil until something has been changed.
    var homeRows: [HomeEntry]? = nil
    var home: [HomeEntry] {
        get { homeRows ?? HomeEntry.standard.filter { !hiddenRows.contains($0.name) } }
        set { homeRows = newValue }
    }

    init() {}

    /// Settings saved by an older version lack the newer ones. Those keep their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let v = try? c.decode(T.self, forKey: key) { value = v } }
        read(.maxHeight, &maxHeight); read(.minHeight, &minHeight); read(.maxGB, &maxGB); read(.hideCam, &hideCam); read(.hideHDR, &hideHDR)
        read(.hideHEVC, &hideHEVC); read(.onlyCached, &onlyCached); read(.sortBy, &sortBy); read(.autoPlay, &autoPlay); read(.autoNext, &autoNext); read(.skipIntro, &skipIntro)
        read(.resume, &resume); read(.skip, &skip); read(.speed, &speed); read(.audioLanguage, &audioLanguage); read(.externalPlayer, &externalPlayer)
        read(.subtitleLanguage, &subtitleLanguage); read(.autoSubtitles, &autoSubtitles); read(.subtitleSize, &subtitleSize); read(.subtitleLift, &subtitleLift)
        read(.theme, &theme); read(.posterSize, &posterSize); read(.posterStyle, &posterStyle); read(.startPage, &startPage); read(.hiddenRows, &hiddenRows); read(.homeRows, &homeRows); read(.prefetch, &prefetch); read(.listOrder, &listOrder); read(.searches, &searches); read(.rotation, &rotation)
        hiddenRows = hiddenRows.map(OldNames.english)
        homeRows = homeRows?.map { row in var row = row; row.name = OldNames.english(row.name); return row }
    }
}

enum SubtitlePlace {
    static let all: [(name: String, lift: Int)] = [("Bottom", 0), ("A little higher", 6), ("Higher", 14), ("Middle", 42), ("Top", 80)]
}

enum Language {
    static let all = [("swe", "Swedish"), ("fin", "Finnish"), ("eng", "English"), ("nor", "Norwegian"), ("dan", "Danish"), ("deu", "German"), ("fra", "French"), ("spa", "Spanish")]
    private static let words = ["swe": ["swedish", "svenska"], "fin": ["finnish", "suomi", "finska"], "eng": ["english", "engelska"], "nor": ["norwegian", "norsk"], "dan": ["danish", "dansk"],
                                "deu": ["german", "deutsch"], "fra": ["french", "français"], "spa": ["spanish", "español"]]
    /// Does a track name inside a file, such as "Track 2 - [Swedish]", speak this language?
    static func matches(_ track: String, _ code: String) -> Bool {
        let name = track.lowercased()
        return (words[code] ?? []).contains { name.contains($0) }
    }
}

enum Ranking {
    static func order(_ sources: [Source], _ p: Preferences) -> [Source] {
        visible(sources, p).map { ($0, score($0, p)) }.sorted {
            let ready = ($0.0.isReady, $1.0.isReady)
            if p.sortBy != "best" && ready.0 != ready.1 { return ready.0 }
            if p.sortBy == "seeders", ($0.0.seeders ?? 0) != ($1.0.seeders ?? 0) { return ($0.0.seeders ?? 0) > ($1.0.seeders ?? 0) }
            if p.sortBy == "small" { return ($0.0.size ?? .infinity) < ($1.0.size ?? .infinity) }
            return p.sortBy == "best" && $0.1 != $1.1 ? $0.1 > $1.1 : ($0.0.size ?? 0) > ($1.0.size ?? 0)
        }.map(\.0)
    }
    static func visible(_ sources: [Source], _ p: Preferences) -> [Source] {
        sources.filter { s in
            let r = s.release
            if p.hideCam && r.cam { return false }
            if p.hideHDR && (r.hdr || r.dolbyVision) { return false }
            if p.hideHEVC && r.hevc { return false }
            if p.minHeight > 0 && r.height > 0 && r.height < p.minHeight { return false }
            if p.onlyCached && s.kind == "magnet" && s.cachedOn.isEmpty { return false }
            if p.maxGB > 0, let size = s.size, size > Double(p.maxGB) * 1_073_741_824 { return false }
            return true
        }
    }
    static func score(_ s: Source, _ p: Preferences) -> Int {
        let r = s.release
        // Ready to play beats everything, then the best picture inside the chosen limit.
        var n = s.isReady ? 10_000 : 0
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

extension Source {
    /// The file name without dots, underscores and file type: easier to read in a list.
    var readableName: String {
        var text = name.split(separator: "\n").first.map(String.init) ?? name
        text = text.split(separator: "/").last.map(String.init) ?? text
        text = text.replacingOccurrences(of: "\\.(mkv|mp4|avi|m4v|mov|ts|webm)$", with: "", options: [.regularExpression, .caseInsensitive])
        guard !text.contains(" ") else { return text }
        let c = Array(text)
        func digit(_ i: Int) -> Bool { c.indices.contains(i) && c[i].isNumber }
        // A dot between two single digits belongs to the number, as in 5.1.
        text = String(c.indices.map { i in
            let number = digit(i - 1) && !digit(i - 2) && digit(i + 1) && !digit(i + 2)
            return c[i] == "_" || (c[i] == "." && !number) ? " " : c[i]
        })
        return text.trimmingCharacters(in: .whitespaces)
    }
}
