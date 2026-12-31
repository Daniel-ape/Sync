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
    @Published private(set) var hasMDBList = Secrets.read("mdblist") != nil
    private let imdb = IMDbStore()
    /// Goes up when new scores from IMDb have arrived.
    @Published private(set) var imdbRound = 0
    private var scores: [String: (all: [Rating], read: Date)] = [:]
    @Published var preferences = Preferences() { didSet { store(preferences, "preferences" + suffix) } }
    @Published private(set) var profiles = [Profile.first]
    @Published private(set) var profile = Profile.first
    @Published var notice: String?
    /// Profiles with a PIN. The codes are in the Keychain and never part of a backup.
    @Published private(set) var locked: Set<String> = []

    private let folder: URL
    /// The first profile keeps the plain names, the others get their own files and keys.
    private var suffix: String { profile.id == Profile.first.id ? "" : "." + profile.id }
    private var libraryFile: URL { folder.appendingPathComponent("library\(suffix).json") }
    private var details: [String: (title: Title, read: Date)] = [:]
    /// Files are written in order on their own queue, so that playback and scrolling never wait for them.
    private let disk = DispatchQueue(label: "library", qos: .utility)
    private var renewing: Task<TraktLogin, Error>?

    init() {
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let saved: [Addon] = restore("addons") { addons = saved }
        services = Service.allCases.filter { Secrets.read("debrid." + $0.rawValue) != nil }
        if let saved: [Profile] = restore("profiles"), !saved.isEmpty { profiles = saved }
        // The Keychain outlives a deleted app. A new installation must not start with an old code.
        if UserDefaults.standard.string(forKey: "profile") == nil { Secrets.write("pin." + Profile.first.id, nil) }
        locked = Set(profiles.map(\.id).filter { Secrets.read("pin." + $0) != nil })
        select(profiles.first { $0.id == UserDefaults.standard.string(forKey: "profile") } ?? profiles[0])
    }

    // MARK: Profiles. Each has its own library, preferences and Trakt login. Debrid and packages are shared.

    func select(_ new: Profile) {
        settle()
        renewing = nil
        profile = new
        UserDefaults.standard.set(new.id, forKey: "profile")
        library = (try? Data(contentsOf: libraryFile)).flatMap { try? JSONDecoder().decode(Library.self, from: $0) } ?? Library()
        preferences = restore("preferences" + suffix) ?? Preferences()
        trakt = Secrets.read("trakt" + suffix).flatMap { try? JSONDecoder().decode(TraktLogin.self, from: Data($0.utf8)) }
    }

    func isLocked(_ p: Profile) -> Bool { locked.contains(p.id) }

    /// The grown-up whose PIN is asked for before a kids profile is changed.
    var guardian: Profile? { profiles.first { !$0.isKids && isLocked($0) } }

    func setPin(_ code: String?, for p: Profile) {
        Secrets.write("pin." + p.id, code)
        if code == nil { locked.remove(p.id) } else { locked.insert(p.id) }
        UserDefaults.standard.removeObject(forKey: "pinMisses")
        UserDefaults.standard.removeObject(forKey: "pinWait")
    }

    /// Set after five wrong codes. Kept on disk, so that restarting the app does not help.
    var pinWait: Date? {
        let end = Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: "pinWait"))
        return end > Date() ? end : nil
    }

    func tryPin(_ code: String, for p: Profile) -> Bool {
        guard pinWait == nil else { return false }
        if Secrets.read("pin." + p.id) == code {
            UserDefaults.standard.removeObject(forKey: "pinMisses")
            return true
        }
        let misses = UserDefaults.standard.integer(forKey: "pinMisses") + 1
        UserDefaults.standard.set(misses, forKey: "pinMisses")
        if misses % 5 == 0 { UserDefaults.standard.set(Date().addingTimeInterval(misses >= 10 ? 300 : 30).timeIntervalSince1970, forKey: "pinWait") }
        return false
    }

    func save(_ edited: Profile) {
        if let i = profiles.firstIndex(where: { $0.id == edited.id }) { profiles[i] = edited } else { profiles.append(edited) }
        if profile.id == edited.id { profile = edited }
        store(profiles, "profiles")
    }

    func remove(_ old: Profile) {
        guard profiles.count > 1, old.id != Profile.first.id else { return }
        if profile.id == old.id { select(profiles[0]) }
        settle()
        profiles.removeAll { $0.id == old.id }
        store(profiles, "profiles")
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("library.\(old.id).json"))
        UserDefaults.standard.removeObject(forKey: "preferences." + old.id)
        Secrets.write("trakt." + old.id, nil)
        Secrets.write("pin." + old.id, nil)
        locked.remove(old.id)
    }

    private func store<T: Encodable>(_ value: T, _ key: String) { UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key) }
    private func restore<T: Decodable>(_ key: String) -> T? { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private func saveLibrary() {
        let copy = library, file = libraryFile
        disk.async { try? JSONEncoder().encode(copy).write(to: file, options: .atomic) }
    }
    /// Waits until everything is on disk, before a file is read or replaced.
    private func settle() { disk.sync {} }

    // MARK: Titles

    func fullTitle(_ title: Title) async throws -> Title {
        // Read again after some hours, so new episodes show up in an app that is never closed.
        if let ready = details[title.id], Date().timeIntervalSince(ready.read) < 4 * 3600 { return ready.title }
        let full = try await catalog.details(title.id, title.kind)
        details[title.id] = (full, Date())
        return full
    }

    // MARK: Similar titles

    /// Titles like this one: from TMDB or Trakt when connected, otherwise by genre.
    func similar(_ title: Title) async -> [Title] {
        let movie = title.kind == .movie
        if profile.isKids {
            let pool = (try? await catalog.list(title.kind, .popular, genre: "Family")) ?? []
            return Similar.pick(title, from: pool.filter(KidsRule.allows))
        }
        if hasTMDB, let id = title.tmdb, let found = try? await tmdb?.titles((movie ? "movie/" : "tv/") + id + "/recommendations", title.kind), !found.isEmpty { return found }
        if trakt?.isConnected == true,
           let found = try? await titles(HomeEntry(name: "", origin: .trakt, path: (movie ? "movies/" : "shows/") + title.id + "/related", kind: title.kind)), !found.isEmpty { return found }
        var pool: [Title] = []
        for genre in title.genres.prefix(2) { pool += (try? await catalog.list(title.kind, .popular, genre: genre)) ?? [] }
        return Similar.pick(title, from: pool)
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
        settle()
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
        settle()
        for person in backup.people {
            try JSONEncoder().encode(person.library).write(to: libraryFile(person.profile), options: .atomic)
            store(person.preferences, "preferences" + suffix(person.profile))
        }
        profiles = backup.people.map(\.profile)
        store(profiles, "profiles")
        locked = Set(profiles.map(\.id).filter { Secrets.read("pin." + $0) != nil })
        select(first.profile)
        addons = backup.addons
        store(addons, "addons")
        var missing = 0
        for link in backup.packages {
            do { _ = try await packages.add(link: link) } catch {
                missing += 1
                packages.add(log: "error", "\(link): \(error.localizedDescription)")
            }
        }
        return "\(backup.people.count) profiles restored" + (missing > 0 ? ". \(missing) packages could not be downloaded, see the log." : ".")
    }

    /// Plays from the first second next time.
    func rewind(_ target: Target) {
        library.rewind(target)
        saveLibrary()
    }

    /// Starts a series over. What has been seen stays seen.
    func watchAgain(_ full: Title) -> Target? {
        let first = library.watchAgain(full)
        saveLibrary()
        return first
    }

    func clearHistory() {
        library.watched = []
        library.progress = [:]
        library.again = nil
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
        // Several rows can ask at the same time. A renewal works only once, so they share it.
        let work = renewing ?? Task { try await Trakt(login: login).refreshed() }
        renewing = work
        defer { if renewing == work { renewing = nil } }
        let fresh = try await work.value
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

    // MARK: What this profile may see

    var homeRows: [HomeEntry] { profile.isKids ? KidsRule.rows : preferences.home }
    func allows(_ title: Title) -> Bool { !profile.isKids || KidsRule.allows(title) }

    /// One page of the popular list. `read` is how far the catalog has been read, which is more than what is shown when some of it is hidden.
    func browse(_ kind: Kind, genre: String?, skip: Int) async throws -> (titles: [Title], read: Int) {
        guard profile.isKids else {
            let all = try await catalog.list(kind, .popular, genre: genre, skip: skip)
            return (all, all.count)
        }
        let all = try await catalog.list(kind, .popular, genre: "Family", skip: skip)
        return (all.filter { t in KidsRule.allows(t) && genre.map { t.genres.contains($0) } ?? true }, all.count)
    }

    func search(_ text: String, _ kind: Kind) async throws -> [Title] {
        let found = try await catalog.search(text, kind)
        guard profile.isKids else { return found }
        // Search results often come without genres. Then the title itself has to tell.
        var kept: [(Int, Title)] = []
        await withTaskGroup(of: (Int, Title?).self) { group in
            for (i, t) in found.prefix(20).enumerated() {
                group.addTask { t.genres.isEmpty ? (i, try? await self.fullTitle(t)) : (i, t) }
            }
            for await (i, t) in group { if let t, KidsRule.allows(t) { kept.append((i, t)) } }
        }
        return kept.sorted { $0.0 < $1.0 }.map(\.1)
    }

    // MARK: People, from TMDB

    func people(_ title: Title) async -> [Person] {
        guard !profile.isKids, let client = tmdb else { return [] }
        return (try? await client.people(title)) ?? []
    }
    func page(_ person: Person) async throws -> PersonPage {
        guard let client = tmdb else { throw EngineError("TMDB is not connected") }
        return try await client.page(person)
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
            // A kids profile hides some of every page, so there the pages are counted instead of the titles.
            let found = try await catalog.list(kind, list, genre: genre, skip: profile.isKids ? (page - 1) * 50 : have).filter { $0.kind == kind }
            return found.filter(allows)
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

    func setMDBList(_ key: String?) async throws {
        let clean = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let clean { try await MDBList(key: clean).check() }
        Secrets.write("mdblist", clean)
        scores = [:]
        hasMDBList = clean != nil
    }

    func updateIMDb() async {
        do {
            if try await imdb.update() { scores = [:]; imdbRound += 1 }
        } catch { packages.add(log: "warn", "IMDb: \(error.localizedDescription)") }
    }

    /// Scores from MDBList when connected, and from TMDB and Trakt themselves. IMDb always comes with the title.
    func ratings(_ title: Title) async -> [Rating] {
        if let ready = scores[title.id], Date().timeIntervalSince(ready.read) < 6 * 3600 { return ready.all }
        var first = Rating("imdb", title.rating.flatMap(Double.init))
        // IMDb's own file is the freshest, and it knows the votes.
        if let own = await imdb.find(title.id) {
            first = Rating("imdb", own.rating)
            first?.votes = IMDbData.short(own.votes)
        }
        var all: [Rating] = []
        var complete = true
        if let key = Secrets.read("mdblist") {
            do { all = try await MDBList(key: key).ratings(title.id, title.kind) } catch {
                complete = false
                if !Task.isCancelled { packages.add(log: "warn", "Ratings: \(error.localizedDescription)") }
            }
        }
        if !all.contains(where: { $0.source == "TMDB" }), let id = title.tmdb, let client = tmdb, let r = Rating("tmdb", try? await client.score(id, title.kind)) { all.append(r) }
        if !all.contains(where: { $0.source == "Trakt" }), let login = trakt, login.isConnected, let r = Rating("trakt", try? await Trakt(login: login).score(title.id, title.kind)) { all.append(r) }
        all = Rating.sorted([first].compactMap { $0 } + all)
        if complete, !Task.isCancelled { scores[title.id] = (all, Date()) }
        return all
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
        let places = addons.filter { $0.enabled && $0.subtitles }.map(\.base) + [AddonClient.openSubtitles]
        await withTaskGroup(of: (Int, [Subtitle]).self) { group in
            for (i, base) in places.enumerated() { group.addTask { (i, (try? await AddonClient().subtitles(base, target)) ?? []) } }
            var parts: [(Int, [Subtitle])] = []
            for await part in group { parts.append(part) }
            var seen = Set<String>()
            all = parts.sorted { $0.0 < $1.0 }.flatMap(\.1).filter { seen.insert($0.url).inserted }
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
