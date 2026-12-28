import Foundation

// MARK: Pick for me

enum Mood: String, CaseIterable, Identifiable {
    case any = "Surprise us", funny = "Funny", tense = "Tense", scary = "Scary", cozy = "Cozy", epic = "Epic", mind = "Mind-bending", love = "Romantic", real = "True stories"
    var id: String { rawValue }
    var genres: [String] {
        switch self {
        case .any: return []
        case .funny: return ["Comedy"]
        case .tense: return ["Thriller", "Crime"]
        case .scary: return ["Horror"]
        case .cozy: return ["Family", "Animation"]
        case .epic: return ["Adventure", "Action"]
        case .mind: return ["Sci-Fi", "Mystery"]
        case .love: return ["Romance"]
        case .real: return ["Documentary", "History"]
        }
    }
    var icon: String {
        switch self {
        case .any: return "sparkles"
        case .funny: return "face.smiling"
        case .tense: return "bolt.heart"
        case .scary: return "moon.stars"
        case .cozy: return "cup.and.saucer"
        case .epic: return "mountain.2"
        case .mind: return "brain"
        case .love: return "heart"
        case .real: return "globe"
        }
    }
}

/// Cards that one or more people go through in turn. Everybody sees the same cards, and the yes votes are counted.
struct Deck: Equatable {
    let titles: [Title]
    let people: Int
    private(set) var person = 0
    private(set) var index = 0
    private(set) var votes: [String: Int] = [:]

    init(_ titles: [Title], people: Int) { self.titles = titles; self.people = max(people, 1) }

    var current: Title? { titles.indices.contains(index) ? titles[index] : nil }
    var upcoming: Title? { titles.indices.contains(index + 1) ? titles[index + 1] : nil }
    /// This person is through, and someone else is waiting.
    var waiting: Bool { current == nil && person + 1 < people }
    var finished: Bool { current == nil && person + 1 >= people }

    mutating func vote(_ yes: Bool) {
        guard let t = current else { return }
        if yes { votes[t.id, default: 0] += 1 }
        index += 1
    }
    mutating func nextPerson() {
        guard waiting else { return }
        person += 1
        index = 0
    }
    /// Most votes first. Ties keep the order of the deck.
    var ranked: [Title] {
        titles.enumerated().filter { votes[$0.element.id] != nil }
            .sorted { (votes[$0.element.id]!, -$0.offset) > (votes[$1.element.id]!, -$1.offset) }.map(\.element)
    }
    var matches: [Title] { ranked.filter { votes[$0.id] == people } }

    /// Chooses the cards: things from the person's own list first, nothing already seen, nothing too long.
    static func choose(own: [Title], popular: [Title], watched: Set<String>, minutes: Int?, count: Int = 12) -> [Title] {
        let started = Set(watched.map { String($0.prefix { $0 != ":" }) })
        var used = Set<String>()
        func fits(_ t: Title) -> Bool {
            guard !started.contains(t.id), t.poster != nil, !used.contains(t.id) else { return false }
            if let minutes { guard let m = t.minutes, m <= minutes else { return false } }
            used.insert(t.id)
            return true
        }
        let mine = own.shuffled().filter(fits).prefix(count / 3)
        let rest = popular.shuffled().filter { fits($0) && (Double($0.rating ?? "") ?? 10) >= 6 }.prefix(count - mine.count)
        return (Array(mine) + rest).shuffled()
    }
}

// MARK: Calendar

struct Airing: Identifiable, Equatable {
    let title: Title
    let episode: Episode
    let date: Date
    var id: String { title.id + ":" + episode.id }

    /// Episodes from a week back and three months on, in order.
    static func list(_ series: [Title], now: Date = Date()) -> [Airing] {
        let from = now.addingTimeInterval(-7 * 86_400), to = now.addingTimeInterval(90 * 86_400)
        return series.flatMap { t in
            t.episodes.compactMap { e in
                guard e.season > 0, let date = e.aired, date >= from, date <= to else { return nil }
                return Airing(title: t.light, episode: e, date: date)
            }
        }
        .sorted { ($0.date, $0.title.name, $0.episode.number) < ($1.date, $1.title.name, $1.episode.number) }
    }

    /// When to tell about it. A date without a time becomes six in the evening.
    func reminder(_ calendar: Calendar = .current) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let p = utc.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        guard p.hour == 0, p.minute == 0 else { return date }
        return calendar.date(from: DateComponents(year: p.year, month: p.month, day: p.day, hour: 18)) ?? date
    }
}

// MARK: Statistics

/// One film or episode watched to the end in the app.
struct Seen: Codable, Equatable {
    var id: String
    var name: String
    var kind: Kind
    var minutes: Int
    var genres: [String]
    var date: Date
}

struct Stats: Equatable {
    var minutes = 0, movies = 0, episodes = 0, streak = 0
    /// Minutes for the last seven days, today last.
    var week = [Int](repeating: 0, count: 7)
    var genres: [(name: String, minutes: Int)] = []
    var favorite: (name: String, episodes: Int)?

    static func == (a: Stats, b: Stats) -> Bool { a.minutes == b.minutes && a.week == b.week && a.streak == b.streak }

    init(_ history: [Seen], now: Date = Date(), calendar: Calendar = .current) {
        var byGenre: [String: Int] = [:], bySeries: [String: Int] = [:], days = Set<Date>()
        let today = calendar.startOfDay(for: now)
        for s in history {
            minutes += s.minutes
            if s.kind == .movie { movies += 1 } else { episodes += 1; bySeries[s.name, default: 0] += 1 }
            for g in s.genres.prefix(3) { byGenre[g, default: 0] += s.minutes }
            let day = calendar.startOfDay(for: s.date)
            days.insert(day)
            let ago = calendar.dateComponents([.day], from: day, to: today).day ?? 99
            if (0..<7).contains(ago) { week[6 - ago] += s.minutes }
        }
        genres = byGenre.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(5).map { (name: $0.key, minutes: $0.value) }
        favorite = bySeries.max { ($0.value, $1.key) < ($1.value, $0.key) }.map { (name: $0.key, episodes: $0.value) }
        // A streak is still alive if nothing has been watched yet today.
        var day = days.contains(today) ? today : calendar.date(byAdding: .day, value: -1, to: today)!
        while days.contains(day) { streak += 1; day = calendar.date(byAdding: .day, value: -1, to: day)! }
    }
}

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
