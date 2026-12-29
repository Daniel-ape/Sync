import Foundation

struct TraktLogin: Codable, Equatable {
    var clientID: String
    var clientSecret: String
    var access = ""
    var refresh = ""
    var expires = Date.distantPast
    var user = ""
    var isConnected: Bool { !access.isEmpty }
}

struct DeviceCode { var code: String; var userCode: String; var page: String; var interval: Double; var expires: Date }

/// A list on Trakt that can be a row on Home.
struct TraktCatalog: Codable, Hashable, Identifiable {
    var path: String
    var name: String
    /// nil when the list mixes films and series.
    var kind: Kind? = nil
    var id: String { path }
    var paged: Bool { !path.hasPrefix("recommendations") && path != "movies/boxoffice" }

    static let standard = [
        TraktCatalog(path: "shows/trending", name: "Series everyone is watching", kind: .series),
        TraktCatalog(path: "movies/trending", name: "Movies everyone is watching", kind: .movie),
        TraktCatalog(path: "recommendations/shows", name: "Series for you", kind: .series),
        TraktCatalog(path: "recommendations/movies", name: "Movies for you", kind: .movie),
        TraktCatalog(path: "shows/popular", name: "Popular series on Trakt", kind: .series),
        TraktCatalog(path: "movies/popular", name: "Popular movies on Trakt", kind: .movie),
        TraktCatalog(path: "shows/watched/weekly", name: "Most watched series this week", kind: .series),
        TraktCatalog(path: "movies/watched/weekly", name: "Most watched movies this week", kind: .movie),
        TraktCatalog(path: "shows/anticipated", name: "Anticipated series", kind: .series),
        TraktCatalog(path: "movies/anticipated", name: "Anticipated movies", kind: .movie),
        TraktCatalog(path: "movies/boxoffice", name: "Box office", kind: .movie),
    ]
}

struct Trakt {
    var login: TraktLogin
    var http = HTTP.live
    private let base = "https://api.trakt.tv"

    init(login: TraktLogin, http: HTTP = .live) { self.login = login; self.http = http }

    private func call(_ method: String, _ path: String, _ body: HTTP.Body = .none, signed: Bool = true) async throws -> (JSON, Int) {
        var headers = ["trakt-api-version": "2", "trakt-api-key": login.clientID, "Content-Type": "application/json", "User-Agent": "Sync/1.6"]
        if signed { headers["Authorization"] = "Bearer " + login.access }
        return try await http.request(method, base + path, headers: headers, body: body)
    }

    func score(_ id: String, _ kind: Kind) async throws -> Double? {
        let (json, status) = try await call("GET", "/\(kind == .movie ? "movies" : "shows")/\(id)/ratings", signed: false)
        return status == 200 ? json["rating"].string.flatMap(Double.init) : nil
    }

    private func signed(_ method: String, _ path: String, _ body: HTTP.Body = .none) async throws -> JSON {
        let (json, status) = try await call(method, path, body)
        if status == 401 { throw EngineError("Your Trakt sign-in is no longer valid. Connect again.") }
        guard status < 400 || status == 409 else { throw EngineError("Trakt answered with error \(status)") }
        return json
    }

    func start() async throws -> DeviceCode {
        let (j, status) = try await call("POST", "/oauth/device/code", .json(["client_id": login.clientID]), signed: false)
        guard status == 200, let code = j["device_code"].string, let user = j["user_code"].string else { throw EngineError("Trakt did not accept the Client ID") }
        return DeviceCode(code: code, userCode: user, page: j["verification_url"].string ?? "https://trakt.tv/activate", interval: j["interval"].double ?? 5, expires: Date().addingTimeInterval(j["expires_in"].double ?? 600))
    }

    /// nil means the person has not approved yet.
    func poll(_ code: DeviceCode) async throws -> TraktLogin? {
        let (j, status) = try await call("POST", "/oauth/device/token", .json(["code": code.code, "client_id": login.clientID, "client_secret": login.clientSecret]), signed: false)
        switch status {
        case 200: return filled(j)
        case 400, 429: return nil
        case 401, 403: throw EngineError("Trakt did not accept the Client Secret")
        case 410: throw EngineError("The code has expired. Start again.")
        case 418: throw EngineError("You declined the sign-in on Trakt")
        default: throw EngineError("Trakt answered with error \(status)")
        }
    }

    func refreshed() async throws -> TraktLogin {
        guard login.expires.timeIntervalSinceNow < 3600 else { return login }
        let (j, status) = try await call("POST", "/oauth/token", .json(["refresh_token": login.refresh, "client_id": login.clientID, "client_secret": login.clientSecret, "redirect_uri": "urn:ietf:wg:oauth:2.0:oob", "grant_type": "refresh_token"]), signed: false)
        guard status == 200 else { throw EngineError("Your Trakt sign-in is no longer valid. Connect again.") }
        return filled(j)
    }

    private func filled(_ j: JSON) -> TraktLogin {
        var new = login
        new.access = j["access_token"].string ?? ""
        new.refresh = j["refresh_token"].string ?? ""
        new.expires = Date().addingTimeInterval(j["expires_in"].double ?? 86_400)
        return new
    }

    func user() async throws -> String { try await signed("GET", "/users/settings")["user"]["username"].string ?? "Connected" }

    /// Trakt hands out long lists one page at a time, sometimes fewer than asked for. An empty page is the end.
    private func pages(_ path: String, limit: Int) async throws -> [JSON] {
        var all: [JSON] = [], last = Data()
        for page in 1...200 {
            let items = try await signed("GET", path + (path.contains("?") ? "&" : "?") + "page=\(page)&limit=\(limit)").array
            let print = (try? JSONSerialization.data(withJSONObject: items.compactMap(\.raw), options: .sortedKeys)) ?? Data()
            // The same page twice means there is only one.
            if items.isEmpty || print == last { break }
            last = print
            all += items
        }
        return all
    }

    func watchlist() async throws -> [(id: String, kind: Kind)] {
        try await pages("/sync/watchlist", limit: 100).compactMap { item in
            let kind: Kind = item["type"].string == "movie" ? .movie : .series
            guard let id = item[kind == .movie ? "movie" : "show"]["ids"]["imdb"].string, item["type"].string == "movie" || item["type"].string == "show" else { return nil }
            return (id, kind)
        }
    }

    func watched() async throws -> Set<String> {
        var keys = Set(try await pages("/sync/watched/movies", limit: 250).compactMap { $0["movie"]["ids"]["imdb"].string })
        for show in try await pages("/sync/watched/shows?extended=progress", limit: 100) {
            guard let id = show["show"]["ids"]["imdb"].string else { continue }
            for season in show["seasons"].array { for episode in season["episodes"].array { keys.insert(Target.key(id, season["number"].int, episode["number"].int)) } }
        }
        return keys
    }

    func titles(_ catalog: TraktCatalog, page: Int = 1, limit: Int = 40) async throws -> [Title] {
        guard page == 1 || catalog.paged else { return [] }
        return try await signed("GET", "/" + catalog.path + "?page=\(page)&limit=\(limit)").array.compactMap { item in
            // Some lists hold the film itself, others wrap it with a count or a date.
            let kind: Kind = item["movie"].raw != nil ? .movie : item["show"].raw != nil ? .series : catalog.kind ?? .movie
            let wrapped = item[kind == .movie ? "movie" : "show"], m = wrapped.raw == nil ? item : wrapped
            guard let id = m["ids"]["imdb"].string, let name = m["title"].string else { return nil }
            var t = Title(id: id, kind: kind, name: name)
            t.year = m["year"].string
            t.tmdb = m["ids"]["tmdb"].string
            t.poster = "https://images.metahub.space/poster/small/\(id)/img"
            t.background = "https://images.metahub.space/background/medium/\(id)/img"
            return t
        }
    }

    /// The person's own lists, and lists by others that they have liked.
    func lists() async throws -> [TraktCatalog] {
        let mine = try await signed("GET", "/users/me/lists?page=1&limit=100").array
        let liked = ((try? await signed("GET", "/users/likes/lists?page=1&limit=100"))?.array ?? []).map { $0["list"] }
        var seen = Set<String>()
        return (mine + liked).compactMap { list in
            guard let id = list["ids"]["trakt"].string, let name = list["name"].string, seen.insert(id).inserted else { return nil }
            return TraktCatalog(path: "lists/\(id)/items/movie,show", name: name)
        }
    }

    func setListed(_ title: Title, _ on: Bool) async throws {
        _ = try await signed("POST", "/sync/watchlist" + (on ? "" : "/remove"), .json([title.kind == .movie ? "movies" : "shows": [["ids": ["imdb": title.id]]]]))
    }

    static func item(_ target: Target) -> [String: Any] {
        guard let e = target.episode else { return ["movies": [["ids": ["imdb": target.title.id]]]] }
        return ["shows": [["ids": ["imdb": target.title.id], "seasons": [["number": e.season, "episodes": [["number": e.number]]]]] as [String: Any]]]
    }
    func setWatched(_ target: Target, _ on: Bool) async throws { _ = try await signed("POST", "/sync/history" + (on ? "" : "/remove"), .json(Trakt.item(target))) }

    func setSeason(_ title: Title, _ season: Int, _ on: Bool) async throws {
        _ = try await signed("POST", "/sync/history" + (on ? "" : "/remove"), .json(["shows": [["ids": ["imdb": title.id], "seasons": [["number": season]]] as [String: Any]]]))
    }

    enum Scrobble: String { case start, pause, stop }
    func scrobble(_ action: Scrobble, _ target: Target, percent: Double) async throws {
        var body: [String: Any] = ["progress": percent]
        if let e = target.episode {
            body["show"] = ["ids": ["imdb": target.title.id]]
            body["episode"] = ["season": e.season, "number": e.number]
        } else { body["movie"] = ["ids": ["imdb": target.title.id]] }
        _ = try await signed("POST", "/scrobble/" + action.rawValue, .json(body))
    }
}
