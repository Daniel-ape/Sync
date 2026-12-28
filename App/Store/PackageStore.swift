import Combine
import Foundation

/// The App Store edition has no packages. This keeps the log, and answers "none" to everything else.
@MainActor
final class PackageStore: ObservableObject {
    let packages: [InstalledPackage] = []
    @Published private(set) var log: [LogLine] = []

    func search(_ request: SearchRequest, found: @escaping @MainActor ([ProviderReport]) -> Void) async {}
    func warmUp() async {}

    // MARK: Log

    func add(log level: String, _ text: String) {
        log.append(LogLine(level: level, text: text))
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }

    func clearLog() { log = [] }

    var logText: String { log.map { "\($0.time.formatted(date: .omitted, time: .standard)) [\($0.level)] \($0.text)" }.joined(separator: "\n") }
}
