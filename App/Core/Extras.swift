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
