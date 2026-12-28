import Combine
import Foundation

@MainActor
final class AppModel: ObservableObject {
    let packages = PackageStore()
    let catalog = Catalog()
    @Published private(set) var library = Library()
    @Published private(set) var addons: [Addon] = []
    @Published private(set) var services: [Service] = []
    @Published private(set) var trakt: TraktLogin?
    @Published private(set) var hasTMDB = Secrets.read("tmdb") != nil
    @Published var preferences = Preferences() { didSet { store(preferences, "preferences" + suffix) } }
    @Published private(set) var profiles = [Profile.first]
    @Published private(set) var profile = Profile.first
    @Published var notice: String?

    private let folder: URL
    /// The first profile keeps the plain names, the others get their own files and keys.
    private var suffix: String { profile.id == Profile.first.id ? "" : "." + profile.id }
    private var libraryFile: URL { folder.appendingPathComponent("library\(suffix).json") }
    private var details: [String: Title] = [:]

    init() {
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let saved: [Addon] = restore("addons") { addons = saved }
        services = Service.allCases.filter { Secrets.read("debrid." + $0.rawValue) != nil }
        if let saved: [Profile] = restore("profiles"), !saved.isEmpty { profiles = saved }
        select(profiles.first { $0.id == UserDefaults.standard.string(forKey: "profile") } ?? profiles[0])
    }

    // MARK: Profiles. Each has its own library, preferences and Trakt login. Debrid and packages are shared.

    func select(_ new: Profile) {
        profile = new
        UserDefaults.standard.set(new.id, forKey: "profile")
        library = (try? Data(contentsOf: libraryFile)).flatMap { try? JSONDecoder().decode(Library.self, from: $0) } ?? Library()
        preferences = restore("preferences" + suffix) ?? Preferences()
        trakt = Secrets.read("trakt" + suffix).flatMap { try? JSONDecoder().decode(TraktLogin.self, from: Data($0.utf8)) }
    }

    func save(_ edited: Profile) {
        if let i = profiles.firstIndex(where: { $0.id == edited.id }) { profiles[i] = edited } else { profiles.append(edited) }
        if profile.id == edited.id { profile = edited }
        store(profiles, "profiles")
    }

    func remove(_ old: Profile) {
        guard profiles.count > 1, old.id != Profile.first.id else { return }
        if profile.id == old.id { select(profiles[0]) }
        profiles.removeAll { $0.id == old.id }
        store(profiles, "profiles")
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("library.\(old.id).json"))
        UserDefaults.standard.removeObject(forKey: "preferences." + old.id)
        Secrets.write("trakt." + old.id, nil)
    }

    private func store<T: Encodable>(_ value: T, _ key: String) { UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key) }
    private func restore<T: Decodable>(_ key: String) -> T? { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private func saveLibrary() { try? JSONEncoder().encode(library).write(to: libraryFile, options: .atomic) }

    // MARK: Titles

    func fullTitle(_ title: Title) async throws -> Title {
        if let ready = details[title.id] { return ready }
        let full = try await catalog.details(title.id, title.kind)
        details[title.id] = full
        return full
    }

    // MARK: Pick for me and the calendar

    func suggestions(kind: Kind?, mood: Mood, minutes: Int?) async throws -> [Title] {
        let kinds = kind.map { [$0] } ?? Kind.allCases
        let genres: [String?] = mood.genres.isEmpty ? [nil] : mood.genres
        var popular: [Title] = [], problem: Error?
        for k in kinds { for g in genres { for start in [0, 50] {
            do { popular += try await catalog.list(k, .popular, genre: g, skip: start) } catch { problem = error }
        } } }
        if popular.isEmpty, let problem { throw problem }
        let own = library.watchlist.filter { t in kinds.contains(t.kind) && (mood.genres.isEmpty || t.genres.contains(where: mood.genres.contains)) }
        return Deck.choose(own: own, popular: popular, watched: library.watched.union(library.progress.keys), minutes: minutes)
    }

    /// Titles like this one: from TMDB or Trakt when connected, otherwise by genre.
    func similar(_ title: Title) async -> [Title] {
        let movie = title.kind == .movie
        if hasTMDB, let id = title.tmdb, let found = try? await tmdb?.titles((movie ? "movie/" : "tv/") + id + "/recommendations", title.kind), !found.isEmpty { return found }
        if trakt?.isConnected == true,
           let found = try? await titles(HomeEntry(name: "", origin: .trakt, path: (movie ? "movies/" : "shows/") + title.id + "/related", kind: title.kind)), !found.isEmpty { return found }
        var pool: [Title] = []
        for genre in title.genres.prefix(2) { pool += (try? await catalog.list(title.kind, .popular, genre: genre)) ?? [] }
        return Similar.pick(title, from: pool)
    }

    /// New episodes of every series in the list or being watched.
    func airings() async -> [Airing] {
        var seen = Set<String>()
        let series = (library.watchlist + library.continueWatching.map(\.target.title)).filter { $0.kind == .series && seen.insert($0.id).inserted }.prefix(80)
        var full: [Title] = []
        for start in stride(from: 0, to: series.count, by: 6) {
            await withTaskGroup(of: Title?.self) { group in
                for t in series[start..<min(start + 6, series.count)] { group.addTask { try? await self.fullTitle(t) } }
                for await t in group { if let t { full.append(t) } }
            }
        }
        return Airing.list(full)
    }

    func refreshReminders() async {
        guard preferences.episodeAlerts else { return }
        let list = await airings()
        // Nothing back can also mean no internet. Then the old reminders are better than none.
        if !list.isEmpty { await Reminders.schedule(list) }
    }

    // MARK: Library, mirrored to Trakt when connected

    func toggleList(_ title: Title) {
        let on = library.toggleList(title)
        saveLibrary()
        toTrakt { try await $0.setListed(title, on) }
    }

    func setWatched(_ target: Target, _ on: Bool, full: Title) {
        if on { library.markWatched(target, full: full) } else { library.unmarkWatched(target) }
        saveLibrary()
        toTrakt { try await $0.setWatched(target, on) }
    }

    func setSeason(_ season: Int, of full: Title, watched on: Bool) {
        guard library.markSeason(season, of: full, watched: on) else { return }
        saveLibrary()
        toTrakt { try await $0.setSeason(full, season, on) }
    }

    // MARK: Backup

    private func suffix(_ p: Profile) -> String { p.id == Profile.first.id ? "" : "." + p.id }
    private func libraryFile(_ p: Profile) -> URL { folder.appendingPathComponent("library\(suffix(p)).json") }

    func makeBackup() throws -> URL {
        saveLibrary()
        let people = profiles.map { p in
            Backup.Person(profile: p, library: (try? Data(contentsOf: libraryFile(p))).flatMap { try? JSONDecoder().decode(Library.self, from: $0) } ?? Library(),
                          preferences: restore("preferences" + suffix(p)) ?? Preferences())
        }
        let backup = Backup(people: people, addons: addons, packages: packages.packages.map(\.source).filter { $0.hasPrefix("http") })
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Sync-backup.json")
        try JSONEncoder().encode(backup).write(to: file, options: .atomic)
        return file
    }

    /// Replaces profiles, lists and history here. Packages are fetched again from their links.
    func restoreBackup(_ data: Data) async throws -> String {
        guard let backup = try? JSONDecoder().decode(Backup.self, from: data), let first = backup.people.first else { throw EngineError("This file is not a Sync backup") }
        for person in backup.people {
            try JSONEncoder().encode(person.library).write(to: libraryFile(person.profile), options: .atomic)
            store(person.preferences, "preferences" + suffix(person.profile))
        }
        profiles = backup.people.map(\.profile)
        store(profiles, "profiles")
        select(first.profile)
        addons = backup.addons
        store(addons, "addons")
        var missing = 0
        #if !STORE
        for link in backup.packages {
            do { _ = try await packages.add(link: link) } catch {
                missing += 1
                packages.add(log: "error", "\(link): \(error.localizedDescription)")
            }
        }
        #endif
        return "\(backup.people.count) profiles restored" + (missing > 0 ? ". \(missing) packages could not be downloaded, see the log." : ".")
    }

    func clearHistory() {
        library.watched = []
        library.progress = [:]
        saveLibrary()
    }

    func forget(_ title: Title) {
        library.forget(title.id)
        saveLibrary()
    }

    func removeFromContinue(_ item: Progress) {
        library.progress[item.id] = nil
        saveLibrary()
    }

    func report(_ target: Target, position: Double, duration: Double, full: Title) {
        guard target.isCatalog else { return }
        _ = library.report(target, position: position, duration: duration, full: full)
        saveLibrary()
    }

    func scrobble(_ action: Trakt.Scrobble, _ target: Target, position: Double, duration: Double) {
        guard duration > 0, target.isCatalog else { return }
        toTrakt { try await $0.scrobble(action, target, percent: min(position / duration * 100, 100)) }
    }

    // MARK: Trakt

    func setTrakt(_ login: TraktLogin?) {
        trakt = login
        Secrets.write("trakt" + suffix, login.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) })
    }

    private func traktClient() async throws -> Trakt? {
        guard let login = trakt, login.isConnected else { return nil }
        let fresh = try await Trakt(login: login).refreshed()
        if fresh != login, trakt == login { setTrakt(fresh) }
        return Trakt(login: fresh)
    }

    private func toTrakt(_ work: @escaping (Trakt) async throws -> Void) {
        guard trakt?.isConnected == true else { return }
        Task {
            do { if let client = try await traktClient() { try await work(client) } }
            catch { packages.add(log: "error", "Trakt: \(error.localizedDescription)") }
        }
    }

    // MARK: Searches

    private var finders: [String: (finder: SourceFinder, made: Date)] = [:]

    /// The search for one title. It is kept for a while, so opening the same title again shows the sources at once.
    func finder(for target: Target) -> SourceFinder {
        let key = ([target.id] + packages.packages.filter(\.enabled).map(\.id) + addons.filter { $0.enabled && $0.streams }.map(\.id) + services.map(\.rawValue)).joined(separator: " ")
        if let old = finders[key], Date().timeIntervalSince(old.made) < 20 * 60, old.finder.running || !old.finder.all.isEmpty { return old.finder }
        let new = SourceFinder()
        finders[key] = (new, Date())
        if finders.count > 10, let oldest = finders.min(by: { $0.value.made < $1.value.made })?.key { finders[oldest] = nil }
        return new
    }

    /// Starts looking while the person is still reading about the title.
    func prefetch(_ target: Target) {
        guard preferences.prefetch else { return }
        let finder = finder(for: target)
        Task { await finder.search(target, self) }
    }

    // MARK: Rows on Home

    /// One page of a row. `have` is how many titles are already shown.
    func titles(_ row: HomeEntry, page: Int = 1, have: Int = 0) async throws -> [Title] {
        switch row.origin {
        case .library: return []
        case .catalog:
            let parts = row.path.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard let kind = row.kind, let list = Catalog.List(rawValue: parts[0]) else { return [] }
            let genre = list == .new ? String(Calendar.current.component(.year, from: Date())) : parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
            return try await catalog.list(kind, list, genre: genre, skip: have).filter { $0.kind == kind }
        case .trakt:
            guard let client = try await traktClient() else { throw EngineError("Trakt is not connected") }
            return try await client.titles(TraktCatalog(path: row.path, name: row.name, kind: row.kind), page: page)
        case .tmdb:
            guard let client = tmdb else { throw EngineError("TMDB is not connected") }
            return try await client.titles(row.path, row.kind, page: page)
        case .addon:
            return try await catalog.fetch(row.path + (have > 0 ? "/skip=\(have)" : "") + ".json", row.kind ?? .movie)
        }
    }
    /// Can this row be filled right now?
    func reaches(_ row: HomeEntry) -> Bool {
        switch row.origin {
        case .library: return false
        case .trakt: return trakt?.isConnected == true
        case .tmdb: return hasTMDB
        case .catalog, .addon: return true
        }
    }

    var tmdb: TMDB? { Secrets.read("tmdb").map { TMDB(key: $0) } }
    func setTMDB(_ key: String?) async throws {
        let clean = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let clean { try await TMDB(key: clean).check() }
        Secrets.write("tmdb", clean)
        hasTMDB = clean != nil
    }

    func traktLists() async throws -> [TraktCatalog] {
        guard let client = try await traktClient() else { throw EngineError("Trakt is not connected") }
        return try await client.lists()
    }

    /// Adds what Trakt knows to the library here. Nothing local is removed.
    func syncTrakt() async throws -> String {
        let owner = profile.id
        guard let client = try await traktClient() else { throw EngineError("Trakt is not connected") }
        let seen = try await client.watched()
        guard owner == profile.id else { return "" }
        library.watched.formUnion(seen)
        var added = 0
        for item in try await client.watchlist() where !library.watchlist.contains(where: { $0.id == item.id }) {
            guard let title = try? await catalog.details(item.id, item.kind) else { continue }
            guard owner == profile.id else { return "" }
            library.watchlist.append(title.light)
            added += 1
        }
        saveLibrary()
        return "\(seen.count) watched and \(added) new in your list"
    }

    // MARK: Debrid

    func debrid(_ service: Service) -> Debrid? { Secrets.read("debrid." + service.rawValue).map { Debrid(service: service, key: $0) } }

    func connect(_ service: Service, key: String) async throws -> String {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let line = try await Debrid(service: service, key: clean).account()
        Secrets.write("debrid." + service.rawValue, clean)
        if !services.contains(service) { services.append(service) }
        return line
    }

    func disconnect(_ service: Service) {
        Secrets.write("debrid." + service.rawValue, nil)
        services.removeAll { $0 == service }
    }

    /// Services in the order worth trying for this source.
    func order(for source: Source) -> [Service] { services.sorted { a, b in source.cachedOn.contains(a) && !source.cachedOn.contains(b) } }

    func open(_ source: Source, _ target: Target) async throws -> Stream {
        if source.kind == "direct" { return Stream(url: source.url, name: source.name, headers: source.headers) }
        guard !services.isEmpty else { throw EngineError("This source needs a debrid service. Connect one in Settings.") }
        var last: Error = EngineError("The source could not be opened")
        for service in order(for: source) {
            guard let client = debrid(service) else { continue }
            do { return try await client.stream(source, target) } catch {
                try Task.checkCancellation()
                last = error
                packages.add(log: "warn", "\(service.name): \(error.localizedDescription)")
            }
        }
        throw last
    }

    // MARK: Add-ons

    func addAddon(_ link: String) async throws -> String {
        let addon = try await AddonClient().load(link)
        addons.removeAll { $0.id == addon.id }
        addons.append(addon)
        store(addons, "addons")
        return addon.name
    }
    func setAddon(_ addon: Addon, enabled: Bool) {
        guard let i = addons.firstIndex(of: addon) else { return }
        addons[i].enabled = enabled
        store(addons, "addons")
    }
    func removeAddon(_ addon: Addon) {
        addons.removeAll { $0.id == addon.id }
        store(addons, "addons")
    }

    func subtitles(_ target: Target) async -> [Subtitle] {
        guard target.isCatalog else { return [] }
        var all: [Subtitle] = []
        for base in addons.filter({ $0.enabled && $0.subtitles }).map(\.base) + [AddonClient.openSubtitles] {
            if let found = try? await AddonClient().subtitles(base, target) { all += found }
        }
        let first = preferences.subtitleLanguage
        let rank = { (s: Subtitle) in s.lang == first ? 0 : s.lang == "eng" ? 1 : 2 }
        return all.enumerated().sorted { (rank($0.element), $0.element.lang, $0.offset) < (rank($1.element), $1.element.lang, $1.offset) }.map(\.element)
    }
}

/// One search for something to play. Lives as long as the source sheet or the auto play screen.
@MainActor
final class SourceFinder: ObservableObject {
    @Published private(set) var all: [Source] = []
    @Published private(set) var running = false
    @Published private(set) var problems = 0
    @Published private(set) var origins = 0
    @Published private(set) var answers: [Answer] = []
    private var checked = Set<String>()
    /// Where each address and file already stands in `all`.
    private var places: [String: Int] = [:]
    private var work: Task<Void, Never>?
    private var checking: Task<Void, Never>?

    /// Runs once. The search goes on even if the page is closed, and whoever asks again joins it.
    func search(_ target: Target, _ app: AppModel) async {
        if work == nil {
            running = true
            work = Task { await run(target, app); running = false }
        }
        await work?.value
    }

    private func run(_ target: Target, _ app: AppModel) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                await app.packages.search(target.request) { reports in
                    for r in reports {
                        self.origins += 1
                        if r.error != nil { self.problems += 1 }
                        self.note(r.provider, r.sources.count, r.error)
                        self.add(r.sources)
                    }
                    Task { await self.checkCache(app) }
                }
            }
            for addon in app.addons where addon.enabled && addon.streams {
                group.addTask { @MainActor in
                    self.origins += 1
                    do {
                        let list = try await AddonClient().sources(addon, target)
                        self.add(list)
                        self.note(addon.name, list.count, nil)
                    } catch {
                        self.note(addon.name, 0, error.localizedDescription)
                        self.problems += 1
                        app.packages.add(log: "error", "\(addon.name): \(error.localizedDescription)")
                    }
                    await self.checkCache(app)
                }
            }
        }
        await checkCache(app)
    }

    private func note(_ name: String, _ count: Int, _ error: String?) {
        if let i = answers.firstIndex(where: { $0.name == name }) { answers[i].count += count; answers[i].error = answers[i].error ?? error }
        else { answers.append(Answer(name: name, count: count, error: error)) }
    }

    func again(_ target: Target, _ app: AppModel) async {
        guard !running else { return }
        all = []
        answers = []
        problems = 0
        origins = 0
        checked = []
        places = [:]
        work = nil
        await search(target, app)
    }

    /// The same torrent often comes from several places. Keep the first, note the best seeder count.
    private func add(_ new: [Source]) {
        var list = all
        for source in new {
            let file = source.hash.map { $0 + "|" + (source.fileName ?? "") }
            if let same = places[source.url] ?? file.flatMap({ places[$0] }) {
                list[same].seeders = max(list[same].seeders ?? 0, source.seeders ?? 0)
            } else {
                places[source.url] = list.count
                if let file { places[file] = list.count }
                list.append(source)
            }
        }
        if list != all { all = list }
    }

    /// Asks what is ready to play. Answers that come close together share one question.
    private func checkCache(_ app: AppModel) async {
        if checking == nil {
            checking = Task {
                while true {
                    guard !Set(all.compactMap(\.hash)).subtracting(checked).isEmpty else { break }
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    let hashes = Set(all.compactMap(\.hash)).subtracting(checked)
                    checked.formUnion(hashes)
                    await withTaskGroup(of: (Service, Set<String>?, String).self) { group in
                        for service in app.services where service.canCheckCache {
                            guard let client = app.debrid(service) else { continue }
                            group.addTask {
                                do { return (service, try await client.cached(Array(hashes)), "") } catch { return (service, nil, error.localizedDescription) }
                            }
                        }
                        for await (service, found, problem) in group {
                            guard let found else { app.packages.add(log: "error", "\(service.name): \(problem)"); continue }
                            var list = all
                            for i in list.indices where list[i].hash.map(found.contains) == true && !list[i].cachedOn.contains(service) { list[i].cached = list[i].cachedOn + [service] }
                            if list != all { all = list }
                        }
                    }
                }
                checking = nil
            }
        }
        await checking?.value
    }
}
