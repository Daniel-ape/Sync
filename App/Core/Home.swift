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

    var from: String { ["library": "Yours", "catalog": "Cinemeta", "trakt": "Trakt", "tmdb": "TMDB", "addon": "Addons"][origin.rawValue]! }

    static func catalog(_ name: String, _ kind: Kind, _ list: Catalog.List = .popular, _ genre: String = "") -> HomeEntry {
        HomeEntry(name: name, origin: .catalog, path: list.rawValue + "|" + genre, kind: kind)
    }
    static func trakt(_ c: TraktCatalog) -> HomeEntry { HomeEntry(name: c.name, origin: .trakt, path: c.path, kind: c.kind) }

    static let library = [HomeEntry(name: "Continue watching: series", origin: .library, path: "continue", kind: .series),
                          HomeEntry(name: "Continue watching: movies", origin: .library, path: "continue", kind: .movie),
                          HomeEntry(name: "My list", origin: .library, path: "watchlist")]
    static let lists: [HomeEntry] = [
        catalog("Popular series", .series), catalog("Popular movies", .movie), catalog("New series", .series, .new), catalog("New movies", .movie, .new),
        catalog("Top rated popular series", .series, .rated), catalog("Top rated popular movies", .movie, .rated),
        catalog("Action", .movie, .popular, "Action"), catalog("Crime series", .series, .popular, "Crime"), catalog("Comedy", .movie, .popular, "Comedy"),
        catalog("Sci-fi", .movie, .popular, "Sci-Fi"), catalog("Thriller", .movie, .popular, "Thriller"), catalog("Horror", .movie, .popular, "Horror"),
        catalog("Family", .movie, .popular, "Family"), catalog("Animated series", .series, .popular, "Animation"), catalog("Documentaries", .movie, .popular, "Documentary")]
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
            return HomeEntry(name: "List from Trakt", origin: .trakt, path: "lists/\(parts[1])/items/movie,show")
        }
        if host.hasSuffix("themoviedb.org"), parts.count >= 2, parts[0] == "list" {
            // The address reads "list/123-name".
            let id = parts[1].prefix { $0.isNumber }, name = parts[1].dropFirst(id.count + 1)
            return id.isEmpty ? nil : HomeEntry(name: name.isEmpty ? "List from TMDB" : pretty(String(name)), origin: .tmdb, path: "list/\(id)")
        }
        return nil
    }
    private static func pretty(_ slug: String) -> String {
        let words = slug.replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// The app was in Swedish up to 1.10. Rows saved then get their English name, and names people wrote themselves are left alone.
enum OldNames {
    private static let rows = [
        "Serier du tittar på": "Continue watching: series",
        "Filmer du tittar på": "Continue watching: movies",
        "Min lista": "My list",
        "Populära serier": "Popular series",
        "Populära filmer": "Popular movies",
        "Nya serier": "New series",
        "Nya filmer": "New movies",
        "Populära serier med bäst betyg": "Top rated popular series",
        "Populära filmer med bäst betyg": "Top rated popular movies",
        "Kriminalserier": "Crime series",
        "Komedi": "Comedy",
        "Skräck": "Horror",
        "Familj": "Family",
        "Animerade serier": "Animated series",
        "Dokumentärer": "Documentaries",
        "Lista från Trakt": "List from Trakt",
        "Trendar i veckan: serier": "Trending this week: series",
        "Trendar i veckan: filmer": "Trending this week: movies",
        "Populära serier på TMDB": "Popular series on TMDB",
        "Populära filmer på TMDB": "Popular movies on TMDB",
        "Högst betyg: serier": "Top rated: series",
        "Högst betyg: filmer": "Top rated: movies",
        "Serier som sänds nu": "Series on the air",
        "Kommande filmer": "Upcoming movies",
        "Serier alla tittar på nu": "Series everyone is watching",
        "Filmer alla tittar på nu": "Movies everyone is watching",
        "Serier för dig": "Series for you",
        "Filmer för dig": "Movies for you",
        "Populära serier på Trakt": "Popular series on Trakt",
        "Populära filmer på Trakt": "Popular movies on Trakt",
        "Mest sedda serier i veckan": "Most watched series this week",
        "Mest sedda filmer i veckan": "Most watched movies this week",
        "Efterlängtade serier": "Anticipated series",
        "Efterlängtade filmer": "Anticipated movies",
        "Biotoppen": "Box office",
        "Lista från TMDB": "List from TMDB",
    ]
    private static let genres = [
        "Äventyr": "Adventure",
        "Animerat": "Animation",
        "Komedi": "Comedy",
        "Kriminal": "Crime",
        "Dokumentär": "Documentary",
        "Familj": "Family",
        "Historia": "History",
        "Skräck": "Horror",
        "Mysterium": "Mystery",
        "Romantik": "Romance",
        "Sci-fi": "Sci-Fi",
        "Krig": "War",
        "Biografi": "Biography",
    ]
    static func english(_ name: String) -> String {
        if let new = rows[name] { return new }
        for (old, new) in [(": filmer", ": movies"), (": serier", ": series")] where name.hasSuffix(old) {
            let start = String(name.dropLast(old.count))
            return (genres[start] ?? start) + new
        }
        return name
    }
}

/// Lists from The Movie Database, with the person's own free key.
struct TMDB {
    var key: String
    var http = HTTP.live

    static let standard = [
        HomeEntry(name: "Trending this week: series", origin: .tmdb, path: "trending/tv/week", kind: .series),
        HomeEntry(name: "Trending this week: movies", origin: .tmdb, path: "trending/movie/week", kind: .movie),
        HomeEntry(name: "Popular series on TMDB", origin: .tmdb, path: "tv/popular", kind: .series),
        HomeEntry(name: "Popular movies on TMDB", origin: .tmdb, path: "movie/popular", kind: .movie),
        HomeEntry(name: "Top rated: series", origin: .tmdb, path: "tv/top_rated", kind: .series),
        HomeEntry(name: "Top rated: movies", origin: .tmdb, path: "movie/top_rated", kind: .movie),
        HomeEntry(name: "Series on the air", origin: .tmdb, path: "tv/on_the_air", kind: .series),
        HomeEntry(name: "Upcoming movies", origin: .tmdb, path: "movie/upcoming", kind: .movie),
    ]

    private func get(_ path: String) async throws -> JSON {
        // The long key is a token and goes in a header, the short one goes in the address.
        let token = key.count > 60
        let address = "https://api.themoviedb.org/3/" + path + (token ? "" : (path.contains("?") ? "&" : "?") + "api_key=" + HTTP.encode(key))
        let (json, status) = try await http.request("GET", address, headers: token ? ["Authorization": "Bearer " + key] : [:])
        if status == 401 { throw EngineError("TMDB did not accept the key") }
        guard status == 200 else { throw EngineError("TMDB answered with error \(status)") }
        return json
    }
    func check() async throws { _ = try await get("configuration") }
    func score(_ id: String, _ kind: Kind) async throws -> Double? { try await get("\(Self.word(kind))/\(id)")["vote_average"].string.flatMap(Double.init) }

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
        if found.isEmpty && !items.isEmpty { throw EngineError("TMDB did not say which titles these are") }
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
        try await get("genre/\(TMDB.word(kind))/list")["genres"].array.compactMap { g in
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
        guard status == 200, m["name"].string != nil else { throw EngineError("This link is not a Stremio addon") }
        let base = String(address.dropLast("/manifest.json".count))
        return m["catalogs"].array.compactMap { c in
            guard let kind = c["type"].string.flatMap(Kind.init(rawValue:)), let id = c["id"].string, !c["extra"].array.contains(where: { $0["isRequired"].bool }), c["extraRequired"].array.isEmpty else { return nil }
            return HomeEntry(name: "\(c["name"].string ?? id): \(kind.label.lowercased())", origin: .addon, path: "\(base)/catalog/\(kind.rawValue)/\(HTTP.encode(id))", kind: kind)
        }
    }
}

// MARK: People

struct Person: Hashable, Identifiable {
    var id: String
    var name: String
    var role: String?
    var photo: String?
}

struct PersonPage {
    var about: String?
    var facts: [(String, String)]
    var photo: String?
    var titles: [Title]
}

extension TMDB {
    /// Directors first, then the cast in order.
    func people(_ title: Title) async throws -> [Person] {
        var number = title.tmdb
        if number == nil {
            let found = try await get("find/\(title.id)?external_source=imdb_id")
            number = found[title.kind == .movie ? "movie_results" : "tv_results"].array.first?["id"].string
        }
        guard let number else { return [] }
        return TMDB.people(try await get(title.kind == .movie ? "movie/\(number)/credits" : "tv/\(number)/aggregate_credits"))
    }

    static func people(_ json: JSON) -> [Person] {
        func person(_ p: JSON, _ role: String?) -> Person? {
            guard let id = p["id"].string, let name = p["name"].string else { return nil }
            return Person(id: id, name: name, role: role.flatMap { $0.isEmpty ? nil : $0 }, photo: p["profile_path"].string.map { "https://image.tmdb.org/t/p/w185" + $0 })
        }
        let makers = json["crew"].array.filter { $0["job"].string == "Director" }.prefix(2).compactMap { person($0, "Director") }
        let cast = json["cast"].array.prefix(24).compactMap { person($0, $0["character"].string ?? $0["roles"].array.first?["character"].string) }
        var seen = Set<String>()
        return (makers + cast).filter { seen.insert($0.id).inserted }
    }

    func page(_ person: Person) async throws -> PersonPage {
        let p = try await get("person/\(person.id)?append_to_response=combined_credits")
        let titles = await withTaskGroup(of: (Int, Title?).self) { group in
            for (i, item) in TMDB.work(p).enumerated() { group.addTask { (i, await self.title(item, nil)) } }
            var all: [(Int, Title)] = []
            for await (i, t) in group { if let t { all.append((i, t)) } }
            return all.sorted { $0.0 < $1.0 }.map(\.1)
        }
        let facts = [("Born", p["birthday"].string), ("Died", p["deathday"].string), ("From", p["place_of_birth"].string)].compactMap { name, value in value.map { (name, $0) } }
        return PersonPage(about: p["biography"].string.flatMap { $0.isEmpty ? nil : $0 }, facts: facts, photo: p["profile_path"].string.map { "https://image.tmdb.org/t/p/w342" + $0 }, titles: titles)
    }

    /// The best known work first. Talk shows and appearances as oneself are left out.
    static func work(_ p: JSON) -> [JSON] {
        let credits = p["combined_credits"], acts = p["known_for_department"].string == "Acting"
        let crew = credits["crew"].array.filter { ["Director", "Creator", "Writer", "Screenplay"].contains($0["job"].string ?? "") }
        let cast = credits["cast"].array.filter { c in
            let role = (c["character"].string ?? "").lowercased()
            let talk = c["genre_ids"].array.contains { [10763, 10764, 10767].contains($0.int ?? 0) }
            return !talk && !role.hasPrefix("self") && !role.contains("himself") && !role.contains("herself")
        }
        var seen = Set<String>()
        return (acts ? cast : crew + cast)
            .filter { seen.insert(($0["media_type"].string ?? "") + ($0["id"].string ?? "")).inserted }
            .sorted { ($0["vote_count"].int ?? 0) > ($1["vote_count"].int ?? 0) }.prefix(36).map { $0 }
    }
}
