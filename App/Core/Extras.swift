import Foundation

// MARK: Lists and searches

enum ListOrder: String, CaseIterable, Identifiable {
    case added, name, rating, year
    var id: String { rawValue }
    var name: String { ["added": "Recently added", "name": "Name", "rating": "Highest rated", "year": "Newest"][rawValue]! }
    static func sort(_ list: [Title], _ order: String) -> [Title] {
        switch ListOrder(rawValue: order) ?? .added {
        case .added: return list
        case .name: return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .rating: return list.sorted { (Double($0.rating ?? "") ?? 0) > (Double($1.rating ?? "") ?? 0) }
        case .year: return list.sorted { ($0.firstYear ?? 0) > ($1.firstYear ?? 0) }
        }
    }
}

enum RecentSearches {
    /// Newest first. Half a word is replaced when the rest of it is typed.
    static func add(_ text: String, to old: [String]) -> [String] {
        let new = text.trimmingCharacters(in: .whitespaces)
        guard !new.isEmpty else { return old }
        return Array(([new] + old.filter { !new.lowercased().hasPrefix($0.lowercased()) }).prefix(8))
    }
}

enum Similar {
    /// Without TMDB or Trakt: popular titles that share the most genres.
    static func pick(_ title: Title, from pool: [Title]) -> [Title] {
        let mine = Set(title.genres)
        var seen: Set<String> = [title.id]
        return pool.enumerated().filter { seen.insert($0.element.id).inserted && !mine.isDisjoint(with: $0.element.genres) }
            .map { ($0.offset, $0.element, mine.intersection($0.element.genres).count) }
            .sorted { ($0.2, -$0.0) > ($1.2, -$1.0) }.prefix(20).map(\.1)
    }
}

// MARK: Ratings

/// What one site thinks of a title, written the way that site writes it.
struct Rating: Identifiable, Equatable {
    var source: String
    var value: String
    /// How many have voted, already shortened.
    var votes: String?
    var id: String { source }

    /// Best known first.
    static let names = [("imdb", "IMDb"), ("tomatoes", "Rotten Tomatoes"), ("popcorn", "RT audience"), ("metacritic", "Metacritic"), ("letterboxd", "Letterboxd"), ("tmdb", "TMDB"), ("trakt", "Trakt")]

    /// nil when the site has no score yet.
    init?(_ source: String, _ number: Double?) {
        let source = source == "tomatoesaudience" ? "popcorn" : source
        guard let number, number > 0, let name = Rating.names.first(where: { $0.0 == source })?.1 else { return nil }
        self.source = name
        switch source {
        case "tomatoes", "popcorn": value = "\(Int(number.rounded()))%"
        case "metacritic": value = "\(Int(number.rounded()))"
        // TMDB and Trakt come as 8.2 from the sites themselves and as 82 from MDBList.
        case "tmdb", "trakt": value = String(format: "%.1f", number > 10 ? number / 10 : number)
        default: value = String(format: "%.1f", number)
        }
    }

    /// One of each, in the usual order. The first one found wins.
    static func sorted(_ all: [Rating]) -> [Rating] { names.compactMap { name in all.first { $0.source == name.1 } } }
}

/// Collects the scores of many sites. The key is free and the person's own.
struct MDBList {
    var key: String
    var http = HTTP.live
    func ratings(_ id: String, _ kind: Kind) async throws -> [Rating] {
        let (json, status) = try await http.request("GET", "https://api.mdblist.com/imdb/\(kind == .movie ? "movie" : "show")/\(id)?apikey=" + HTTP.encode(key))
        if status == 401 || status == 403 { throw EngineError("MDBList did not accept the key") }
        if status == 429 { throw EngineError("The MDBList limit for today is used up") }
        guard status == 200 else { throw EngineError("MDBList answered with error \(status)") }
        return Rating.sorted(json["ratings"].array.compactMap { r in r["source"].string.flatMap { Rating($0, r["value"].string.flatMap(Double.init)) } })
    }
    func check() async throws { _ = try await ratings("tt0111161", .movie) }
}
