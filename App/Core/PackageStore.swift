import Combine
import Foundation

@MainActor
final class PackageStore: ObservableObject {
    @Published private(set) var packages: [InstalledPackage] = []
    @Published private(set) var log: [LogLine] = []

    private struct Loaded { var runtime: PackageRuntime; var providers: [String] }
    private var loaded: [String: Loaded] = [:]
    private var starting: [String: Task<PackageRuntime, Error>] = [:]
    private let folder: URL
    private let listKey = "installed-packages"

    init() {
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Packages")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = UserDefaults.standard.data(forKey: listKey),
           let saved = try? JSONDecoder().decode([InstalledPackage].self, from: data) {
            packages = saved
        }
    }

    // MARK: Installing

    enum AddResult { case installed(String); case vendor(String, [VendorEntry]) }

    func add(link: String) async throws -> AddResult {
        var address = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.contains("://") { address = "https://" + address }
        let text = try await download(address)
        let info = try await classify(text)
        switch info.kind {
        case "vendor":
            return .vendor(info.name ?? "Vendor", info.packages ?? [])
        case "manifest":
            guard let url = info.url, let type = info.type else { throw EngineError("The manifest has no address for the package") }
            let content = try await download(url)
            try await install(InstalledPackage(id: info.id ?? address, name: info.name ?? address, type: type, version: info.version ?? 0,
                                               source: address, enabled: true, accounts: info.accounts ?? []), text: content)
            return .installed(info.name ?? address)
        default:
            let name = info.name ?? URL(string: address)?.lastPathComponent ?? address
            try await install(InstalledPackage(id: address, name: name, type: info.kind, version: 0,
                                               source: address, enabled: true, accounts: []), text: text)
            return .installed(name)
        }
    }

    /// Installs everything a vendor lists. Returns the names that worked and the reasons for the rest.
    func addAll(_ entries: [VendorEntry]) async -> (done: [String], failed: [String]) {
        var done: [String] = [], failed: [String] = []
        for entry in entries {
            do {
                if case .installed(let name) = try await add(link: entry.manifest) { done.append(name) }
            } catch {
                let name = entry.description.isEmpty ? entry.manifest : entry.description
                failed.append("\(name): \(error.localizedDescription)")
                add(log: "error", "\(name): \(error.localizedDescription)")
            }
        }
        return (done, failed)
    }

    private func classify(_ text: String) async throws -> Classified {
        let runtime = try makeRuntime(id: "classify", name: "Import")
        defer { runtime.close() }
        return try await runtime.call("classify", TextRequest(text: text), as: Classified.self)
    }

    private func download(_ address: String) async throws -> String {
        guard let url = Web.url(address) else { throw EngineError("The link is not a web address") }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25))
        if let code = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(code) { throw EngineError("The server answered with error \(code)") }
        return String(decoding: data, as: UTF8.self)
    }

    /// A package is saved only after it has loaded without errors.
    private func install(_ package: InstalledPackage, text: String) async throws {
        let runtime = try makeRuntime(id: package.id, name: package.name)
        do {
            let result = try await runtime.call("load", LoadRequest(type: package.type, text: text, accounts: credentials(package)), as: LoadResult.self)
            loaded.removeValue(forKey: package.id)?.runtime.close()
            loaded[package.id] = Loaded(runtime: runtime, providers: result.providers)
            var saved = package
            saved.providers = result.providers
            saved.needsAppToken = result.needsAppToken
            try save(saved, text: text)
            add(log: "info", "\(package.name): \(result.providers.count) sources (\(result.providers.joined(separator: ", ")))")
        } catch {
            runtime.close()
            throw error
        }
    }

    private func file(_ id: String) -> URL {
        let name = Data(id.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        return folder.appendingPathComponent(String(name.suffix(180)))
    }

    private func save(_ package: InstalledPackage, text: String) throws {
        try text.write(to: file(package.id), atomically: true, encoding: .utf8)
        if let index = packages.firstIndex(where: { $0.id == package.id }) { packages[index] = package } else { packages.append(package) }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(packages) { UserDefaults.standard.set(data, forKey: listKey) }
    }

    // MARK: Accounts a package asks for. Kept per package, so one package never sees another's.

    private func secretName(_ package: InstalledPackage, _ account: PackageAccount) -> String { "package.\(package.id).\(account.alias)" }

    func secret(_ package: InstalledPackage, _ account: PackageAccount) -> AccountSecret? {
        Secrets.read(secretName(package, account)).flatMap { try? JSONDecoder().decode(AccountSecret.self, from: Data($0.utf8)) }
    }

    func setSecret(_ package: InstalledPackage, _ account: PackageAccount, _ secret: AccountSecret?) {
        let text = secret.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }
        Secrets.write(secretName(package, account), text)
        loaded.removeValue(forKey: package.id)?.runtime.close()
    }

    private func credentials(_ package: InstalledPackage) -> [String: AccountInput] {
        var all: [String: AccountInput] = [:]
        for account in package.accounts {
            guard let s = secret(package, account) else { continue }
            all[account.alias] = AccountInput(token: s.token, username: s.username, password: s.password, allowedDomains: account.allowedDomains, inject: account.inject)
        }
        return all
    }

    /// Fetches every package again and installs newer versions. Returns how many changed.
    func updateAll() async -> Int {
        var changed = 0
        for package in packages where package.source.hasPrefix("http") {
            let before = package.version
            do {
                let on = package.enabled
                if case .installed = try await add(link: package.source), let now = packages.first(where: { $0.id == package.id }) {
                    setEnabled(now, on)
                    if now.version != before { changed += 1 }
                }
            } catch { add(log: "warn", "\(package.name) could not be updated: \(error.localizedDescription)") }
        }
        return changed
    }

    func setEnabled(_ package: InstalledPackage, _ on: Bool) {
        guard let index = packages.firstIndex(where: { $0.id == package.id }) else { return }
        packages[index].enabled = on
        persist()
    }

    func remove(_ package: InstalledPackage) {
        for account in package.accounts { Secrets.write(secretName(package, account), nil) }
        packages.removeAll { $0.id == package.id }
        loaded.removeValue(forKey: package.id)?.runtime.close()
        try? FileManager.default.removeItem(at: file(package.id))
        UserDefaults.standard.removeObject(forKey: "package-storage." + package.id)
        persist()
    }

    // MARK: Searching

    /// Searches every active package at once. Each origin is handed over the moment it answers.
    func search(_ request: SearchRequest, found: @escaping @MainActor ([ProviderReport]) -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            for package in packages where package.enabled { group.addTask { await self.run(package, request, found) } }
        }
    }

    private func run(_ package: InstalledPackage, _ request: SearchRequest, _ found: @escaping @MainActor ([ProviderReport]) -> Void) async {
        func empty(_ text: String) { found([ProviderReport(provider: package.name, ms: 0, dropped: 0, sources: [], error: text)]) }
        do {
            let runtime = try await readyRuntime(for: package)
            var feed: AsyncStream<ProviderReport>.Continuation!
            let reports = AsyncStream<ProviderReport> { feed = $0 }
            let out = feed!
            let work = Task {
                defer { out.finish() }
                return try await runtime.call("search", request, as: SearchResult.self) { json in
                    if let r = try? JSONDecoder().decode(ProviderReport.self, from: Data(json.utf8)) { out.yield(r) }
                }
            }
            var links = 0
            for await r in reports {
                links += r.sources.count
                if let error = r.error {
                    add(log: "error", "\(r.provider): \(error)")
                } else {
                    add(log: "info", "\(r.provider): \(r.sources.count) links in \(r.ms) ms" + (r.dropped > 0 ? " (\(r.dropped) invalid or duplicates)" : ""))
                }
                found([r])
            }
            let result = try await work.value
            if result.reports.isEmpty {
                add(log: "warn", "\(package.name): does not support this kind of search")
                empty("Does not support \(request.type == "movie" ? "movies" : "series")")
            }
            if package.needsAppToken == true, links == 0 {
                let text = "The package \(package.name) uses Syncler's own sign-in key, which Sync does not have"
                add(log: "error", text)
                empty(text)
            }
        } catch {
            add(log: "error", "\(package.name): \(error.localizedDescription)")
            empty(error.localizedDescription)
        }
    }

    /// Starts the packages in advance, so the first search does not have to wait for it.
    func warmUp() async {
        for package in packages where package.enabled { _ = try? await readyRuntime(for: package) }
    }

    private func readyRuntime(for package: InstalledPackage) async throws -> PackageRuntime {
        if let ready = loaded[package.id] { return ready.runtime }
        if let busy = starting[package.id] { return try await busy.value }
        let task = Task { @MainActor in
            let text = try String(contentsOf: file(package.id), encoding: .utf8)
            let runtime = try makeRuntime(id: package.id, name: package.name)
            let result = try await runtime.call("load", LoadRequest(type: package.type, text: text, accounts: credentials(package)), as: LoadResult.self)
            loaded[package.id] = Loaded(runtime: runtime, providers: result.providers)
            return runtime
        }
        starting[package.id] = task
        defer { starting[package.id] = nil }
        return try await task.value
    }

    private func makeRuntime(id: String, name: String) throws -> PackageRuntime {
        try PackageRuntime(packageID: id) { [weak self] level, text in
            Task { @MainActor [weak self] in self?.add(log: level, "\(name): \(text)") }
        }
    }

    // MARK: Log

    func add(log level: String, _ text: String) {
        log.append(LogLine(level: level, text: text))
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }

    func clearLog() { log = [] }

    var logText: String { log.map { "\($0.time.formatted(date: .omitted, time: .standard)) [\($0.level)] \($0.text)" }.joined(separator: "\n") }
}
