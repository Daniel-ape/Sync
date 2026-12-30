import Foundation

enum Kind: String, Codable, CaseIterable, Identifiable {
    case movie, series
    var id: String { rawValue }
    var label: String { self == .movie ? "Movies" : "Series" }
}

struct Episode: Codable, Hashable, Identifiable {
    var season: Int
    var number: Int
    var name: String
    var overview: String?
    var thumbnail: String?
    var aired: Date?
    var id: String { "\(season):\(number)" }
    var code: String { String(format: "S%02dE%02d", season, number) }
    var isOut: Bool { aired.map { $0 <= Date() } ?? true }
}

struct Title: Codable, Hashable, Identifiable {
    var id: String
    var kind: Kind
    var name: String
    var year: String?
    var poster: String?
    var background: String?
    var logo: String?
    var overview: String?
    var rating: String?
    var runtime: String?
    var genres: [String] = []
    var cast: [String] = []
    var trailers: [String] = []
    var directors: [String] = []
    var writers: [String] = []
    var country: String?
    var awards: String?
    var released: Date?
    var tmdb: String?
    var tvdb: String?
    var episodes: [Episode] = []

    var firstYear: Int? { year.flatMap { Int($0.prefix(4)) } }
    var minutes: Int? { runtime.flatMap { Int($0.prefix { $0.isNumber }) } }
    var seasons: [Int] {
        let all = Set(episodes.map(\.season))
        return all.filter { $0 > 0 }.sorted() + (all.contains(0) ? [0] : [])
    }
    func episodes(in season: Int) -> [Episode] { episodes.filter { $0.season == season }.sorted { $0.number < $1.number } }
    /// Regular episodes in order, specials left out.
    func episode(after current: Episode) -> Episode? {
        episodes.filter { $0.season > 0 && $0.isOut && ($0.season, $0.number) > (current.season, current.number) }
            .min { ($0.season, $0.number) < ($1.season, $1.number) }
    }
    func episode(before current: Episode) -> Episode? {
        episodes.filter { $0.season > 0 && ($0.season, $0.number) < (current.season, current.number) }
            .max { ($0.season, $0.number) < ($1.season, $1.number) }
    }
    /// Small copy for lists saved on disk.
    var light: Title {
        var copy = self
        copy.episodes = []
        copy.cast = []
        copy.trailers = []
        copy.directors = []
        copy.writers = []
        return copy
    }
}

/// What to play: a movie, or one episode of a series.
struct Target: Codable, Hashable, Identifiable {
    var title: Title
    var episode: Episode?
    var id: String { Target.key(title.id, episode?.season, episode?.number) }
    static func key(_ title: String, _ season: Int?, _ number: Int?) -> String {
        guard let season, let number else { return title }
        return "\(title):\(season):\(number)"
    }
    /// Files opened straight from the cloud have no catalog entry.
    var isCatalog: Bool { title.id.hasPrefix("tt") }
    var label: String { episode.map { "\($0.code) · \($0.name)" } ?? title.year ?? "" }

    var request: SearchRequest {
        let ids = ProviderIds(imdb: title.id, tmdb: title.tmdb, tvdb: title.tvdb)
        return SearchRequest(type: episode == nil ? "movie" : "episode", title: title.name, year: title.firstYear,
                             ids: episode == nil ? ids : nil, showIds: episode == nil ? nil : ids,
                             season: episode?.season, episode: episode?.number, episodeTitle: episode?.name)
    }
}

/// Film and series information from Stremio's open Cinemeta service. No key needed.
struct Catalog {
    var http = HTTP.live
    private let base = "https://v3-cinemeta.strem.io"

    enum List: String { case popular = "top", rated, new = "year" }

    static let genres = ["Action", "Adventure", "Animation", "Comedy", "Crime", "Documentary", "Drama", "Family", "Fantasy", "History", "Horror", "Mystery", "Romance", "Sci-Fi", "Sport", "Thriller", "War", "Western"]

    func list(_ kind: Kind, _ list: List, genre: String? = nil, skip: Int = 0) async throws -> [Title] {
        // Cinemeta's own "imdbRating" list is not ordered by rating, so rank the most popular titles here.
        if list == .rated {
            guard skip == 0 else { return [] }
            var all: [Title] = []
            for start in [0, 50, 100, 150] {
                let page = (try? await self.list(kind, .popular, genre: genre, skip: start)) ?? []
                let have = Set(all.map(\.id))
                all += page.filter { !have.contains($0.id) }
            }
            guard !all.isEmpty else { throw EngineError("The catalog is not responding") }
            return all.filter { $0.rating != nil }.sorted { (Double($0.rating!) ?? 0) > (Double($1.rating!) ?? 0) }
        }
        var extra: [String] = []
        if let genre { extra.append("genre=" + HTTP.encode(genre)) }
        if skip > 0 { extra.append("skip=\(skip)") }
        let tail = extra.isEmpty ? "" : "/" + extra.joined(separator: "&")
        return try await fetch("\(base)/catalog/\(kind.rawValue)/\(list.rawValue)\(tail).json", kind)
    }

    func search(_ text: String, _ kind: Kind) async throws -> [Title] {
        try await fetch("\(base)/catalog/\(kind.rawValue)/top/search=\(HTTP.encode(text)).json", kind)
    }

    func fetch(_ address: String, _ kind: Kind) async throws -> [Title] {
        let (json, status) = try await http.request("GET", address)
        guard status == 200 else { throw EngineError("The catalog answered with error \(status)") }
        var seen = Set<String>()
        return json["metas"].array.compactMap { Catalog.title($0, kind) }.filter { seen.insert($0.id).inserted }
    }

    func details(_ id: String, _ kind: Kind) async throws -> Title {
        let (json, status) = try await http.request("GET", "\(base)/meta/\(kind.rawValue)/\(id).json")
        guard status == 200, let title = Catalog.title(json["meta"], kind) else { throw EngineError("The title was not found in the catalog") }
        return title
    }

    static func title(_ m: JSON, _ kind: Kind) -> Title? {
        guard let id = m["imdb_id"].string ?? m["id"].string, id.hasPrefix("tt"), let name = m["name"].string.map(plain) else { return nil }
        var t = Title(id: id, kind: kind, name: name)
        t.year = (m["releaseInfo"].string ?? m["year"].string).map { $0.hasSuffix("–") || $0.hasSuffix("-") ? String($0) : $0 }
        t.poster = m["poster"].string
        t.background = m["background"].string
        t.logo = m["logo"].string
        t.overview = m["description"].string.map(plain).flatMap { ["plot unknown.", "n/a", ""].contains($0.lowercased()) ? nil : $0 }
        t.rating = m["imdbRating"].string
        t.runtime = m["runtime"].string
        t.genres = m["genres"].strings.isEmpty ? m["genre"].strings : m["genres"].strings
        t.cast = m["cast"].strings.map(plain)
        var clips = Set<String>()
        t.trailers = m["trailers"].array.compactMap { $0["source"].string }.filter { clips.insert($0).inserted }
        t.directors = names(m["director"])
        t.writers = names(m["writer"])
        t.country = m["country"].string
        t.awards = m["awards"].string
        t.released = m["released"].string.flatMap(date)
        t.tmdb = m["moviedb_id"].string
        t.tvdb = m["tvdb_id"].string
        if kind == .series {
            var known = Set<String>()
            t.episodes = m["videos"].array.compactMap { v in
                guard let season = v["season"].int, let number = v["number"].int ?? v["episode"].int, known.insert("\(season):\(number)").inserted else { return nil }
                return Episode(season: season, number: number, name: (v["name"].string ?? v["title"].string).map(plain) ?? "Episode \(number)",
                               overview: (v["overview"].string ?? v["description"].string).map(plain), thumbnail: v["thumbnail"].string,
                               aired: (v["firstAired"].string ?? v["released"].string).flatMap(date))
            }
        }
        return t
    }

    /// The catalog sometimes writes signs as web codes, like O&apos;Dea.
    static func plain(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return [("&apos;", "'"), ("&#39;", "'"), ("&quot;", "\""), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")].reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    /// People come as a list or as one line of text.
    private static func names(_ j: JSON) -> [String] { (j.array.isEmpty ? j.string.map { [$0] } ?? [] : j.strings).map(plain) }

    static func date(_ text: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.date(from: String(text.prefix(19)))
    }
}

extension Title {
    /// The picture for a lying poster. Search results often lack one, but it can be found from the IMDb number.
    var wide: String? { background ?? (id.hasPrefix("tt") ? "https://images.metahub.space/background/medium/\(id)/img" : nil) }
}
