import Combine
import Foundation

struct LogLine: Identifiable {
    let id = UUID()
    let time = Date()
    var level: String
    var text: String
}

/// What went wrong and when, shown under Settings, Log.
@MainActor
final class AppLog: ObservableObject {
    @Published private(set) var lines: [LogLine] = []

    func add(_ level: String, _ text: String) {
        lines.append(LogLine(level: level, text: text))
        if lines.count > 500 { lines.removeFirst(lines.count - 500) }
    }
    func clear() { lines = [] }
    var text: String { lines.map { "\($0.time.formatted(date: .omitted, time: .standard)) [\($0.level)] \($0.text)" }.joined(separator: "\n") }
}
