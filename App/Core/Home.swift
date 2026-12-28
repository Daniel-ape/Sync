import Foundation

/// One row on Home: where its titles come from, and what the person calls it.
struct HomeEntry: Codable, Hashable, Identifiable {
    enum Origin: String, Codable { case library, catalog, trakt, tmdb, addon }
    var name: String
    var origin: Origin
    var path: String
    /// nil when the row mixes films and series.
    var kind: Kind? = nil
    var id: String { origin.rawValue + ":" + path + ":" + (kind?.rawValue ?? "") }

    var from: String { ["library": "Eget", "catalog": "Cinemeta", "trakt": "Trakt", "tmdb": "TMDB", "addon": "Stremio-tillägg"][origin.rawValue]! }

    static func catalog(_ name: String, _ kind: Kind, _ list: Catalog.List = .popular, _ genre: String = "") -> HomeEntry {
        HomeEntry(name: name, origin: .catalog, path: list.rawValue + "|" + genre, kind: kind)
    }
    static func trakt(_ c: TraktCatalog) -> HomeEntry { HomeEntry(name: c.name, origin: .trakt, path: c.path, kind: c.kind) }

    static let library = [HomeEntry(name: "Serier du tittar på", origin: .library, path: "continue", kind: .series),
                          HomeEntry(name: "Filmer du tittar på", origin: .library, path: "continue", kind: .movie),
                          HomeEntry(name: "Min lista", origin: .library, path: "watchlist")]
    static let lists: [HomeEntry] = [
        catalog("Populära serier", .series), catalog("Populära filmer", .movie), catalog("Nya serier", .series, .new), catalog("Nya filmer", .movie, .new),
        catalog("Populära serier med bäst betyg", .series, .rated), catalog("Populära filmer med bäst betyg", .movie, .rated),
        catalog("Action", .movie, .popular, "Action"), catalog("Kriminalserier", .series, .popular, "Crime"), catalog("Komedi", .movie, .popular, "Comedy"),
        catalog("Sci-fi", .movie, .popular, "Sci-Fi"), catalog("Thriller", .movie, .popular, "Thriller"), catalog("Skräck", .movie, .popular, "Horror"),
        catalog("Familj", .movie, .popular, "Family"), catalog("Animerade serier", .series, .popular, "Animation"), catalog("Dokumentärer", .movie, .popular, "Documentary")]
    /// What Home shows until the person changes it.
    static let standard = library + TraktCatalog.standard.prefix(4).map(trakt) + lists

    /// Reads a pasted link to a list on Trakt or TMDB.
    static func link(_ text: String) -> HomeEntry? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), let host = url.host?.lowercased() else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        if host.hasSuffix("trakt.tv"), parts.count >= 4, parts[0] == "users", parts[2] == "lists" {
            return HomeEntry(name: pretty(parts[3]), origin: .trakt, path: "users/\(parts[1])/lists/\(parts[3])/items/movie,show")
        }
        if host.hasSuffix("trakt.tv"), parts.count >= 2, parts[0] == "lists" {
            return HomeEntry(name: "Lista från Trakt", origin: .trakt, path: "lists/\(parts[1])/items/movie,show")
        }
        if host.hasSuffix("themoviedb.org"), parts.count >= 2, parts[0] == "list" {
            // The address reads "list/123-name".
            let id = parts[1].prefix { $0.isNumber }, name = parts[1].dropFirst(id.count + 1)
            return id.isEmpty ? nil : HomeEntry(name: name.isEmpty ? "Lista från TMDB" : pretty(String(name)), origin: .tmdb, path: "list/\(id)")
        }
        return nil
    }
    private static func pretty(_ slug: String) -> String {
        let words = slug.replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// Lists from The Movie Database, with the person's own free key.
struct TMDB {
    var key: String
    var http = HTTP.live

    static let standard = [
        HomeEntry(name: "Trendar i veckan: serier", origin: .tmdb, path: "trending/tv/week", kind: .series),
        HomeEntry(name: "Trendar i veckan: filmer", origin: .tmdb, path: "trending/movie/week", kind: .movie),
        HomeEntry(name: "Populära serier på TMDB", origin: .tmdb, path: "tv/popular", kind: .series),
        HomeEntry(name: "Populära filmer på TMDB", origin: .tmdb, path: "movie/popular", kind: .movie),
        HomeEntry(name: "Högst betyg: serier", origin: .tmdb, path: "tv/top_rated", kind: .series),
        HomeEntry(name: "Högst betyg: filmer", origin: .tmdb, path: "movie/top_rated", kind: .movie),
        HomeEntry(name: "Serier som sänds nu", origin: .tmdb, path: "tv/on_the_air", kind: .series),
        HomeEntry(name: "Kommande filmer", origin: .tmdb, path: "movie/upcoming", kind: .movie),
    ]

    private func get(_ path: String) async throws -> JSON {
        // The long key is a token and goes in a header, the short one goes in the address.
        let token = key.count > 60
        let address = "https://api.themoviedb.org/3/" + path + (token ? "" : (path.contains("?") ? "&" : "?") + "api_key=" + HTTP.encode(key))
        let (json, status) = try await http.request("GET", address, headers: token ? ["Authorization": "Bearer " + key] : [:])
        if status == 401 { throw EngineError("TMDB godkände inte nyckeln") }
        guard status == 200 else { throw EngineError("TMDB svarade med fel \(status)") }
        return json
    }
    func check() async throws { _ = try await get("configuration") }

    private static func word(_ kind: Kind) -> String { kind == .movie ? "movie" : "tv" }

    func titles(_ path: String, _ kind: Kind?, page: Int = 1) async throws -> [Title] {
        let json = try await get(path + (path.contains("?") ? "&" : "?") + "page=\(page)")
        guard page <= json["total_pages"].int ?? 1 else { return [] }
        let items = json["results"].array.isEmpty ? json["items"].array : json["results"].array
        let found = await withTaskGroup(of: (Int, Title?).self) { group in
            for (i, item) in items.enumerated() { group.addTask { (i, await title(item, kind)) } }
            var all: [(Int, Title)] = []
            for await (i, t) in group { if let t { all.append((i, t)) } }
            return all.sorted { $0.0 < $1.0 }.map(\.1)
        }
        if found.isEmpty && !items.isEmpty { throw EngineError("TMDB svarade inte på vilka titlarna är") }
        return found
    }

    /// The rest of the app knows titles by their IMDb number, so each one is looked up once.
    private func title(_ m: JSON, _ fallback: Kind?) async -> Title? {
        let kind: Kind? = m["media_type"].string == "movie" ? .movie : m["media_type"].string == "tv" ? .series : fallback
        guard let kind, let number = m["id"].string, let name = m["title"].string ?? m["name"].string else { return nil }
        let place = TMDB.word(kind) + "/" + number
        var imdb = await TMDBNumbers.shared.read(place)
        if imdb == nil {
            imdb = (try? await get(place + "/external_ids"))?["imdb_id"].string
            if let imdb { await TMDBNumbers.shared.write(place, imdb) }
        }
        guard let imdb, imdb.hasPrefix("tt") else { return nil }
        var t = Title(id: imdb, kind: kind, name: name)
        t.year = (m["release_date"].string ?? m["first_air_date"].string).map { String($0.prefix(4)) }
        t.poster = m["poster_path"].string.map { "https://image.tmdb.org/t/p/w342" + $0 }
        t.background = m["backdrop_path"].string.map { "https://image.tmdb.org/t/p/w1280" + $0 }
        t.overview = m["overview"].string
        t.rating = m["vote_average"].double.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil }
        t.tmdb = number
        return t
    }

    func genres(_ kind: Kind) async throws -> [HomeEntry] {
        try await get("genre/\(TMDB.word(kind))/list?language=sv-SE")["genres"].array.compactMap { g in
            guard let id = g["id"].string, let name = g["name"].string else { return nil }
            return HomeEntry(name: "\(name): \(kind.label.lowercased())", origin: .tmdb, path: "discover/\(TMDB.word(kind))?with_genres=\(id)", kind: kind)
        }
    }

    /// Streaming services in the person's country, the biggest first.
    func services(_ kind: Kind, region: String) async throws -> [HomeEntry] {
        try await get("watch/providers/\(TMDB.word(kind))?watch_region=\(region)")["results"].array
            .sorted { ($0["display_priorities"][region].int ?? 999) < ($1["display_priorities"][region].int ?? 999) }
            .prefix(25).compactMap { p in
                guard let id = p["provider_id"].string, let name = p["provider_name"].string else { return nil }
                return HomeEntry(name: "\(name): \(kind.label.lowercased())", origin: .tmdb, path: "discover/\(TMDB.word(kind))?with_watch_providers=\(id)&watch_region=\(region)", kind: kind)
            }
    }
}

private actor TMDBNumbers {
    static let shared = TMDBNumbers()
    private var known: [String: String] = [:]
    func read(_ place: String) -> String? { known[place] }
    func write(_ place: String, _ imdb: String) { known[place] = imdb }
}

extension AddonClient {
    /// The lists an add-on offers. Those that need a choice or a search first are left out.
    func catalogs(_ link: String) async throws -> [HomeEntry] {
        let address = AddonClient.manifest(link)
        let (m, status) = try await http.request("GET", address)
        guard status == 200, m["name"].string != nil else { throw EngineError("Länken är inget Stremio-tillägg") }
        let base = String(address.dropLast("/manifest.json".count))
        return m["catalogs"].array.compactMap { c in
            guard let kind = c["type"].string.flatMap(Kind.init(rawValue:)), let id = c["id"].string, !c["extra"].array.contains(where: { $0["isRequired"].bool }), c["extraRequired"].array.isEmpty else { return nil }
            return HomeEntry(name: "\(c["name"].string ?? id): \(kind.label.lowercased())", origin: .addon, path: "\(base)/catalog/\(kind.rawValue)/\(HTTP.encode(id))", kind: kind)
        }
    }
}
