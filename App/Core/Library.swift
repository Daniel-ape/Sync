import Foundation

struct Progress: Codable, Identifiable, Equatable {
    var target: Target
    var position: Double
    var duration: Double
    var updated: Date
    var id: String { target.title.id }
    var fraction: Double { duration > 0 ? min(max(position / duration, 0), 1) : 0 }
}

struct Profile: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var color: Int
    /// Name of a drawn picture. Without one the first letter is shown.
    var avatar: String? = nil
    /// Shows only what suits children, and no settings.
    var kids: Bool? = nil
    var isKids: Bool { kids == true }
    static let first = Profile(id: "main", name: "Me", color: 0)
}

/// Everything worth saving outside the phone. Keys and logins are never part of it.
struct Backup: Codable, Equatable {
    struct Person: Codable, Equatable { var profile: Profile; var library: Library; var preferences: Preferences }
    var version = 1
    var people: [Person]
    var addons: [Addon]
    var packages: [String]
}

/// Watchlist, what has been seen, and where to continue. Plain values so the rules can be tested.
struct Library: Codable, Equatable {
    var watchlist: [Title] = []
    var watched: Set<String> = []
    var progress: [String: Progress] = [:]
    /// Series being watched once more, with the episodes seen this time. nil in older files.
    var again: [String: Set<String>]?

    var continueWatching: [Progress] { progress.values.sorted { $0.updated > $1.updated } }

    func isListed(_ title: Title) -> Bool { watchlist.contains { $0.id == title.id } }
    func isWatched(_ target: Target) -> Bool { watched.contains(target.id) }
    func resumePoint(_ target: Target) -> Double? {
        guard let p = progress[target.title.id], p.target.id == target.id, p.position > 30 else { return nil }
        return p.position
    }

    mutating func toggleList(_ title: Title) -> Bool {
        if let index = watchlist.firstIndex(where: { $0.id == title.id }) { watchlist.remove(at: index); return false }
        watchlist.insert(title.light, at: 0)
        return true
    }

    /// Returns true when this finished the film or episode. A finished episode lines up the next one.
    mutating func report(_ target: Target, position: Double, duration: Double, full: Title, now: Date = Date()) -> Bool {
        guard duration > 60, position > 0 else { return false }
        if position / duration >= 0.92 {
            let first = !watched.contains(target.id)
            markWatched(target, full: full, now: now)
            return first
        }
        guard position > 30 else { return false }
        progress[target.title.id] = Progress(target: Target(title: target.title.light, episode: target.episode), position: position, duration: duration, updated: now)
        return false
    }

    mutating func markWatched(_ target: Target, full: Title, now: Date = Date()) {
        watched.insert(target.id)
        if var round = again?[full.id], let episode = target.episode {
            // This time everything has been seen before, so the next episode is simply the one after.
            round.insert(target.id)
            if let next = full.episode(after: episode), next.isOut {
                again?[full.id] = round
                progress[full.id] = Progress(target: Target(title: full.light, episode: next), position: 0, duration: 0, updated: now)
            } else {
                again?[full.id] = nil
                progress[full.id] = nil
            }
            return
        }
        if let episode = target.episode, let next = full.episode(after: episode), !watched.contains(Target.key(full.id, next.season, next.number)) {
            progress[full.id] = Progress(target: Target(title: full.light, episode: next), position: 0, duration: 0, updated: now)
        } else {
            progress[target.title.id] = nil
        }
    }

    /// Marks the episodes of a season that are out. Returns false when there is nothing to mark.
    @discardableResult
    mutating func markSeason(_ season: Int, of full: Title, watched on: Bool, now: Date = Date()) -> Bool {
        let list = full.episodes(in: season).filter(\.isOut)
        guard let last = list.last else { return false }
        for e in list { if on { watched.insert(Target.key(full.id, e.season, e.number)) } else { watched.remove(Target.key(full.id, e.season, e.number)) } }
        // Move "continue" past the season only if it pointed into it.
        if on, progress[full.id]?.target.episode?.season == season { markWatched(Target(title: full, episode: last), full: full, now: now) }
        return true
    }
    /// Seen and released episodes, in one season or in all regular ones.
    func seen(_ season: Int?, of full: Title) -> (seen: Int, all: Int) {
        let list = full.episodes.filter { (season == nil ? $0.season > 0 : $0.season == season) && $0.isOut }
        return (list.filter { watched.contains(Target.key(full.id, $0.season, $0.number)) }.count, list.count)
    }
    func isSeasonWatched(_ season: Int, of full: Title) -> Bool {
        let list = full.episodes(in: season).filter(\.isOut)
        return !list.isEmpty && list.allSatisfy { watched.contains(Target.key(full.id, $0.season, $0.number)) }
    }

    /// Forgets position and everything seen of a title. The watchlist is left alone.
    mutating func forget(_ title: String) {
        progress[title] = nil
        again?[title] = nil
        watched = watched.filter { $0 != title && !$0.hasPrefix(title + ":") }
    }

    mutating func unmarkWatched(_ target: Target) { watched.remove(target.id) }

    /// The episode to offer on a series page.
    func upNext(_ title: Title) -> Episode? {
        if let p = progress[title.id]?.target.episode, let match = title.episodes.first(where: { $0.id == p.id }) { return match }
        let regular = title.episodes.filter { $0.season > 0 && $0.isOut }.sorted { ($0.season, $0.number) < ($1.season, $1.number) }
        let done = again?[title.id] ?? watched
        return regular.first { !done.contains(Target.key(title.id, $0.season, $0.number)) } ?? regular.first
    }

    mutating func rewind(_ target: Target, now: Date = Date()) {
        guard var p = progress[target.title.id], p.target.id == target.id else { return }
        p.position = 0
        p.updated = now
        progress[target.title.id] = p
    }

    mutating func watchAgain(_ full: Title, now: Date = Date()) -> Target? {
        guard let first = full.episodes.filter({ $0.season > 0 && $0.isOut }).min(by: { ($0.season, $0.number) < ($1.season, $1.number) }) else { return nil }
        if again == nil { again = [:] }
        again?[full.id] = []
        progress[full.id] = Progress(target: Target(title: full.light, episode: first), position: 0, duration: 0, updated: now)
        return Target(title: full, episode: first)
    }
}
