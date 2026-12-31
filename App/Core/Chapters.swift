import Foundation

/// A named part of a file. Times are in seconds.
struct Chapter: Equatable {
    var name: String
    var start: Double
    var end: Double

    enum Part { case intro, recap, credits }

    /// What the name says the part is. Names such as "Chapter 3" say nothing.
    private var part: Part? {
        func has(_ words: String) -> Bool { name.range(of: "(?<![a-z])(?:\(words))(?![a-z])", options: [.regularExpression, .caseInsensitive]) != nil }
        if has("recap|previously.*") { return .recap }
        if has("intro|introduction|opening|op|opening (?:credits|titles?|theme)|(?:main )?titles?|title sequence|theme(?: song)?") { return .intro }
        if has("credits|end credits|closing credits|ending|ed|outro|end titles?|closing") { return .credits }
        return nil
    }

    /// The parts worth skipping. Lengths and places that make no sense are left alone, so that a scene called "The Opening" is not taken for one.
    static func parts(_ all: [Chapter], duration: Double) -> [(part: Part, chapter: Chapter)] {
        guard duration > 0 else { return [] }
        return all.compactMap { c in
            let length = c.end - c.start
            switch c.part {
            case .intro?, .recap?: return length >= 8 && length <= 240 && c.start < duration * 0.5 ? (c.part!, c) : nil
            case .credits?: return c.start > duration * 0.6 && length >= 8 ? (.credits, c) : nil
            case nil: return nil
            }
        }
    }
}

/// Decides when the next episode takes over.
enum NextUp {
    /// The card shows from the credits, or for the last 40 seconds when the file does not say where they start.
    static func shows(_ time: Double, _ duration: Double, _ credits: Double?) -> Bool {
        duration > 300 && time >= (credits ?? duration - 40)
    }
    /// The moment it goes on by itself, counted from when the card appeared.
    static func leaves(_ appeared: Double, _ duration: Double, _ credits: Double?) -> Double { min(appeared + (credits == nil ? 37 : 15), duration - 2) }
}

/// What a kids profile may see. The open catalog has no age limits, only genres, so this is deliberately strict.
enum KidsRule {
    static let never: Set<String> = ["Horror", "Thriller", "Crime", "War", "Adult", "Reality-TV", "Talk-Show", "News"]
    /// Family dramas for grown-ups also carry the word Family, so one of these has to be there too.
    static let playful: Set<String> = ["Animation", "Adventure", "Comedy", "Fantasy", "Musical", "Sci-Fi"]
    static func allows(_ t: Title) -> Bool { t.genres.contains("Family") && !playful.isDisjoint(with: t.genres) && never.isDisjoint(with: t.genres) }
    static let genres = ["Adventure", "Animation", "Comedy", "Fantasy", "Sci-Fi"]
    static let rows = HomeEntry.library + [
        .catalog("Family movies", .movie, .popular, "Family"), .catalog("Family series", .series, .popular, "Family"),
        .catalog("Animated movies", .movie, .popular, "Animation"), .catalog("Animated series", .series, .popular, "Animation"),
        .catalog("Top rated family movies", .movie, .rated, "Family"), .catalog("Adventure", .movie, .popular, "Adventure"),
        .catalog("Fantasy", .movie, .popular, "Fantasy")]
}
