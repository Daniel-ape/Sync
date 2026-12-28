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

struct Trakt {
    var login: TraktLogin
    var http = HTTP.live
    private let base = "https://api.trakt.tv"

    init(login: TraktLogin, http: HTTP = .live) { self.login = login; self.http = http }

    private func call(_ method: String, _ path: String, _ body: HTTP.Body = .none, signed: Bool = true) async throws -> (JSON, Int) {
        var headers = ["trakt-api-version": "2", "trakt-api-key": login.clientID, "Content-Type": "application/json", "User-Agent": "Spola/1.0"]
        if signed { headers["Authorization"] = "Bearer " + login.access }
        return try await http.request(method, base + path, headers: headers, body: body)
    }

    private func signed(_ method: String, _ path: String, _ body: HTTP.Body = .none) async throws -> JSON {
        let (json, status) = try await call(method, path, body)
        if status == 401 { throw EngineError("Trakt-inloggningen gäller inte längre. Anslut igen.") }
        guard status < 400 || status == 409 else { throw EngineError("Trakt svarade med fel \(status)") }
        return json
    }

    func start() async throws -> DeviceCode {
        let (j, status) = try await call("POST", "/oauth/device/code", .json(["client_id": login.clientID]), signed: false)
        guard status == 200, let code = j["device_code"].string, let user = j["user_code"].string else { throw EngineError("Trakt godkände inte Client ID") }
        return DeviceCode(code: code, userCode: user, page: j["verification_url"].string ?? "https://trakt.tv/activate", interval: j["interval"].double ?? 5, expires: Date().addingTimeInterval(j["expires_in"].double ?? 600))
    }

    /// nil means the person has not approved yet.
    func poll(_ code: DeviceCode) async throws -> TraktLogin? {
        let (j, status) = try await call("POST", "/oauth/device/token", .json(["code": code.code, "client_id": login.clientID, "client_secret": login.clientSecret]), signed: false)
        switch status {
        case 200: return filled(j)
        case 400, 429: return nil
        case 401, 403: throw EngineError("Trakt godkände inte Client Secret")
        case 410: throw EngineError("Koden har gått ut. Börja om.")
        case 418: throw EngineError("Du nekade inloggningen på Trakt")
        default: throw EngineError("Trakt svarade med fel \(status)")
        }
    }

    func refreshed() async throws -> TraktLogin {
        guard login.expires.timeIntervalSinceNow < 3600 else { return login }
        let (j, status) = try await call("POST", "/oauth/token", .json(["refresh_token": login.refresh, "client_id": login.clientID, "client_secret": login.clientSecret, "redirect_uri": "urn:ietf:wg:oauth:2.0:oob", "grant_type": "refresh_token"]), signed: false)
        guard status == 200 else { throw EngineError("Trakt-inloggningen gäller inte längre. Anslut igen.") }
        return filled(j)
    }

    private func filled(_ j: JSON) -> TraktLogin {
        var new = login
        new.access = j["access_token"].string ?? ""
        new.refresh = j["refresh_token"].string ?? ""
        new.expires = Date().addingTimeInterval(j["expires_in"].double ?? 86_400)
        return new
    }

    func user() async throws -> String { try await signed("GET", "/users/settings")["user"]["username"].string ?? "Ansluten" }

    func watchlist() async throws -> [(id: String, kind: Kind)] {
        try await signed("GET", "/sync/watchlist?limit=200").array.compactMap { item in
            let kind: Kind = item["type"].string == "movie" ? .movie : .series
            guard let id = item[kind == .movie ? "movie" : "show"]["ids"]["imdb"].string, item["type"].string == "movie" || item["type"].string == "show" else { return nil }
            return (id, kind)
        }
    }

    func watched() async throws -> Set<String> {
        var keys = Set(try await signed("GET", "/sync/watched/movies").array.compactMap { $0["movie"]["ids"]["imdb"].string })
        for show in try await signed("GET", "/sync/watched/shows").array {
            guard let id = show["show"]["ids"]["imdb"].string else { continue }
            for season in show["seasons"].array { for episode in season["episodes"].array { keys.insert(Target.key(id, season["number"].int, episode["number"].int)) } }
        }
        return keys
    }

    /// Open to anyone with a Client ID.
    func trending(_ kind: Kind) async throws -> [Title] {
        let (json, status) = try await call("GET", "/\(kind == .movie ? "movies" : "shows")/trending?limit=30", signed: false)
        guard status == 200 else { throw EngineError("Trakt svarade med fel \(status)") }
        return json.array.compactMap { item in
            let m = item[kind == .movie ? "movie" : "show"]
            guard let id = m["ids"]["imdb"].string, let name = m["title"].string else { return nil }
            var t = Title(id: id, kind: kind, name: name)
            t.year = m["year"].string
            t.tmdb = m["ids"]["tmdb"].string
            t.poster = "https://images.metahub.space/poster/small/\(id)/img"
            t.background = "https://images.metahub.space/background/medium/\(id)/img"
            return t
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
