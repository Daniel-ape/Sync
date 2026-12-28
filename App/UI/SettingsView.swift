import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var store: PackageStore
    var switchProfile: () -> Void = {}

    var body: some View {
        NavigationStack {
            List {
                PageTitle(name: "Settings").listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                Section {
                    Button(action: switchProfile) {
                        HStack(spacing: 14) {
                            ProfileMark(profile: app.profile, size: 58)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(app.profile.name).font(.title3.weight(.bold)).foregroundStyle(Theme.paper)
                                Text("Switch or edit profile").font(.subheadline).foregroundStyle(Theme.dim)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.dim)
                        }
                        .padding(.vertical, 6).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Section("Sources") {
                    #if !STORE
                    go("Packages", "shippingbox.fill", count(store.packages.filter(\.enabled).count), on: store.packages.contains { $0.enabled }) { PackagesView() }
                    #endif
                    go("Addons", "puzzlepiece.fill", count(app.addons.filter(\.enabled).count), on: app.addons.contains { $0.enabled }) { AddonsView() }
                    go("Filters and sorting", "line.3.horizontal.decrease", app.preferences.maxHeight == 2160 ? "Up to 4K" : "Up to \(app.preferences.maxHeight)p") { SourceSettings() }
                }
                Section("Cloud services") {
                    // The connected ones first.
                    ForEach(Service.allCases.filter(app.services.contains) + Service.allCases.filter { !app.services.contains($0) }) { s in
                        go(s.name, "bolt.fill", state(app.services.contains(s)), on: app.services.contains(s)) { ServiceView(service: s) }
                    }
                }
                Section("Accounts") {
                    go("Trakt", "arrow.triangle.2.circlepath", app.trakt?.isConnected == true ? app.trakt?.user ?? "Connected" : state(false), on: app.trakt?.isConnected == true) { TraktView() }
                    go("TMDB", "film.stack.fill", state(app.hasTMDB), on: app.hasTMDB) { TMDBRows() }
                }
                Section("Watching") {
                    go("Playback", "play.fill", app.preferences.autoPlay ? "Starts right away" : "Shows sources") { PlaybackSettings() }
                    go("Subtitles and audio", "captions.bubble.fill", app.preferences.autoSubtitles ? Language.all.first { $0.0 == app.preferences.subtitleLanguage }?.1 ?? "" : "Off") { SubtitleSettings() }
                }
                Section("Appearance") {
                    go("Home rows", "square.stack.fill", "\(app.preferences.home.count) rows") { HomeEditor() }
                    go("Screen and posters", "paintbrush.fill", ["portrait": "Locked portrait", "landscape": "Locked landscape"][app.preferences.rotation] ?? "Follows device") { LookSettings() }
                }
                Section("App") {
                    go("Storage and history", "internaldrive.fill") { StorageSettings() }
                    go("Backup", "externaldrive.fill") { BackupView() }
                    go("Log", "text.alignleft") { LogView() }
                }
                Section {
                    VStack(spacing: 12) {
                        SyncLogo(height: 34)
                        Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")").font(.footnote.monospacedDigit()).foregroundStyle(Theme.dim)
                        Text("Sync contains no movies or series. You choose your own sources and are responsible for them being legal. Titles come from Cinemeta, and from Trakt and TMDB if you connect them. This product uses the TMDB API but is not endorsed or certified by TMDB. Subtitles come from OpenSubtitles.")
                            .font(.caption).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                }
                .listRowBackground(Color.clear)
            }
            .movesDock()
            .scrollContentBackground(.hidden)
            .readableRows()
            .background(Theme.ink)
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func count(_ n: Int) -> String { n == 0 ? "None yet" : "\(n) on" }
    private func state(_ on: Bool) -> String { on ? "Connected" : "Not connected" }

    /// A line with an icon tile: red when it is in use, grey when nothing is connected.
    private func go<D: View>(_ name: String, _ icon: String, _ value: String = "", on: Bool = true, @ViewBuilder _ page: @escaping () -> D) -> some View {
        NavigationLink {
            page().scrollContentBackground(.hidden)
                .readableRows()
                .background(Theme.ink)
                .navigationBarTitleDisplayMode(.inline)
                .withoutDock().toolbar(.visible, for: .navigationBar)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(on ? Theme.accent : Color(hex: 0x4A4A4A), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                Text(name).foregroundStyle(Theme.paper)
                Spacer(minLength: 12)
                Text(value).font(.subheadline).foregroundStyle(Theme.dim).lineLimit(1)
            }
            .padding(.vertical, 3)
        }
    }
}

private struct PlaybackSettings: View {
    @EnvironmentObject private var app: AppModel
    var body: some View {
        Form {
            Section {
                Picker("When you tap Play", selection: $app.preferences.autoPlay) { Text("Show sources").tag(false); Text("Start best source").tag(true) }
                Toggle("Resume where you left off", isOn: $app.preferences.resume)
                Toggle("Play next episode automatically", isOn: $app.preferences.autoNext)
                Toggle("Look for sources in advance", isOn: $app.preferences.prefetch)
            } footer: { Text("Looking in advance means the search starts when you open a movie or series, before you tap Play.") }
            Section {
                Picker("Skip forward and back", selection: $app.preferences.skip) { ForEach([10, 15, 30, 60], id: \.self) { Text("\($0) seconds").tag($0) } }
                Picker("Speed", selection: $app.preferences.speed) { ForEach(PlaybackSpeed.all, id: \.self) { Text(PlaybackSpeed.label($0)).tag($0) } }
                Picker("Player", selection: $app.preferences.externalPlayer) { Text("Built-in").tag("none"); ForEach(ExternalPlayer.allCases) { Text($0.name).tag($0.rawValue) } }
            } footer: { Text("External players must be installed. Your position is not saved when you use one.") }
        }
        .navigationTitle("Playback")
    }
}

private struct SourceSettings: View {
    @EnvironmentObject private var app: AppModel
    var body: some View {
        Form {
            Section("Sorting") {
                Picker("Show first", selection: $app.preferences.sortBy) { Text("Best quality").tag("best"); Text("Largest file").tag("large"); Text("Smallest file").tag("small"); Text("Most seeders").tag("seeders") }
            }
            Section("Quality") {
                Picker("Highest", selection: $app.preferences.maxHeight) { Text("4K").tag(2160); Text("1080p").tag(1080); Text("720p").tag(720) }
                Picker("Lowest", selection: $app.preferences.minHeight) { Text("All").tag(0); Text("720p").tag(720); Text("1080p").tag(1080) }
                Picker("Largest file", selection: $app.preferences.maxGB) { Text("No limit").tag(0); ForEach([2, 5, 10, 20, 40, 80], id: \.self) { Text("\($0) GB").tag($0) } }
            }
            Section("Hide") {
                Toggle("Cinema copies", isOn: $app.preferences.hideCam)
                Toggle("HDR and Dolby Vision", isOn: $app.preferences.hideHDR)
                Toggle("HEVC (x265)", isOn: $app.preferences.hideHEVC)
                Toggle("Sources that aren't ready", isOn: $app.preferences.onlyCached)
            }
        }
        .navigationTitle("Filters and sorting")
    }
}

private struct SubtitleSettings: View {
    @EnvironmentObject private var app: AppModel
    var body: some View {
        Form {
            Section("Subtitles") {
                Toggle("Turn on automatically", isOn: $app.preferences.autoSubtitles)
                Picker("Language", selection: $app.preferences.subtitleLanguage) { ForEach(Language.all, id: \.0) { Text($0.1).tag($0.0) } }
                Picker("Size", selection: $app.preferences.subtitleSize) { Text("Small").tag(20); Text("Normal").tag(16); Text("Large").tag(12); Text("Extra large").tag(9) }
            }
            Section("Audio") {
                Picker("Language", selection: $app.preferences.audioLanguage) { Text("File default").tag(""); ForEach(Language.all, id: \.0) { Text($0.1).tag($0.0) } }
            }
        }
        .navigationTitle("Subtitles and audio")
    }
}

private struct LookSettings: View {
    @EnvironmentObject private var app: AppModel
    var body: some View {
        Form {
            Section {
                Picker("Posters", selection: $app.preferences.posterSize) { Text("Small").tag("small"); Text("Medium").tag("medium"); Text("Large").tag("large") }
                Picker("Screen rotation", selection: $app.preferences.rotation) { Text("Locked portrait").tag("portrait"); Text("Locked landscape").tag("landscape"); Text("Follows device").tag("free") }
                Picker("Open app on", selection: $app.preferences.startPage) { ForEach(Page.allCases) { Text($0.name).tag($0.rawValue) } }
            } footer: { Text("Movies always play in landscape. On some iPad versions the system may still rotate the app.") }
        }
        .navigationTitle("Screen and posters")
    }
}

private struct StorageSettings: View {
    @EnvironmentObject private var app: AppModel
    @State private var used = URLCache.shared.currentDiskUsage
    @State private var asking = false
    var body: some View {
        Form {
            Section {
                HStack { Text("Saved images"); Spacer(); Text(ByteCountFormatter.string(fromByteCount: Int64(used), countStyle: .file)).foregroundStyle(Theme.dim) }
                Button("Clear images") { URLCache.shared.removeAllCachedResponses(); used = 0 }
            }
            Section {
                Button("Clear history for \(app.profile.name)", role: .destructive) { asking = true }
            } footer: { Text("My list is kept. Trakt is not changed.") }
        }
        .navigationTitle("Storage and history")
        .confirmationDialog("Clear everything you've watched and started?", isPresented: $asking, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { app.clearHistory() }
        } message: { Text("This can't be undone.") }
    }
}

private struct BackupView: View {
    @EnvironmentObject private var app: AppModel
    @State private var file: URL?
    @State private var choosing = false
    @State private var picked: Data?
    @State private var busy = false
    @State private var message = ""
    var body: some View {
        Form {
            Section {
                if let file { ShareLink("Save backup", item: file) }
                Button(file == nil ? "Create backup" : "Create a new backup") {
                    do { file = try app.makeBackup(); message = "" } catch { message = error.localizedDescription }
                }
            } footer: { Text("Profiles, lists, history, settings, and addon links. Keys and sign-ins are not included. Links may contain your own keys, so don't share the file.") }
            Section {
                Button(busy ? "Restoring…" : "Restore from file") { choosing = true }.disabled(busy)
            } footer: { Text(message) }
        }
        .navigationTitle("Backup")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let allowed = url.startAccessingSecurityScopedResource()
            defer { if allowed { url.stopAccessingSecurityScopedResource() } }
            picked = try? Data(contentsOf: url)
            if picked == nil { message = "The file could not be read." }
        }
        .confirmationDialog("Replace everything in the app now?", isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }), titleVisibility: .visible) {
            Button("Replace", role: .destructive) { if let picked { restore(picked) } }
        } message: { Text("Profiles, lists and history are replaced with those in the file.") }
    }

    private func restore(_ data: Data) {
        busy = true
        Task {
            do { message = try await app.restoreBackup(data) } catch { message = error.localizedDescription }
            busy = false
        }
    }
}

private struct ServiceView: View {
    @EnvironmentObject private var app: AppModel
    let service: Service
    @State private var key = ""
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        Form {
            if app.services.contains(service) {
                Section { Text(message.isEmpty ? "Connected" : message); Button("Disconnect", role: .destructive) { app.disconnect(service); message = "" } }
            } else {
                Section {
                    SecureField("API key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(busy ? "Checking…" : "Connect") { connect() }.disabled(busy || key.isEmpty)
                } footer: { Text(message.isEmpty ? "The key is stored in the device's keychain and is only sent to \(service.name)." : message) }
                if let url = URL(string: service.keyPage) { Section { Link("Get your key from \(service.name)", destination: url) } }
            }
            if !service.canCheckCache { Section { Text("\(service.name) can't say in advance which sources are ready. The app tries them one by one.").font(.footnote).foregroundStyle(Theme.dim) } }
        }
        .navigationTitle(service.name)
        .task { if let c = app.debrid(service) { do { message = try await c.account() } catch { message = error.localizedDescription } } }
    }

    private func connect() {
        busy = true
        Task {
            do { message = try await app.connect(service, key: key); key = "" } catch { message = error.localizedDescription }
            busy = false
        }
    }
}

struct TraktView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.openURL) private var openURL
    @State private var id = ""
    @State private var secret = ""
    @State private var code: DeviceCode?
    @State private var message = ""
    @State private var busy = false

    var body: some View {
        Form {
            if app.trakt?.isConnected == true {
                Section {
                    Button(busy ? "Syncing…" : "Sync now") { run { message = try await app.syncTrakt() } }.disabled(busy)
                    Button("Disconnect", role: .destructive) { app.setTrakt(nil); message = "" }
                } footer: { Text(message.isEmpty ? "What you watch and add to your list is sent to Trakt automatically." : message) }
                Section { NavigationLink { TraktRows() } label: { Text("Add Trakt rows to Home") } }
            } else if let code {
                Section("Enter the code on Trakt") {
                    Text(code.userCode).font(.system(.largeTitle, design: .monospaced).bold()).frame(maxWidth: .infinity).textSelection(.enabled)
                    Button("Copy the code and open Trakt") { UIPasteboard.general.string = code.userCode; if let url = URL(string: code.page) { openURL(url) } }
                }
                Section { HStack { ProgressView(); Text(message.isEmpty ? "Waiting for your approval" : message) } }
            } else {
                Section {
                    TextField("Client ID", text: $id).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Client Secret", text: $secret)
                    Button("Connect") { connect() }.disabled(busy || id.isEmpty || secret.isEmpty)
                } footer: { Text(message.isEmpty ? "Create your own app on Trakt, it takes a minute. Enter urn:ietf:wg:oauth:2.0:oob as the Redirect URI. Then copy the Client ID and Client Secret here." : message) }
                Section { Link("Create an app on Trakt", destination: URL(string: "https://trakt.tv/oauth/applications/new")!) }
            }
        }
        .navigationTitle("Trakt")
        .task(id: code?.code) { await wait() }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        Task {
            do { try await work() } catch { message = error.localizedDescription }
            busy = false
        }
    }

    private func connect() {
        message = ""
        run { code = try await Trakt(login: TraktLogin(clientID: id.trimmingCharacters(in: .whitespaces), clientSecret: secret.trimmingCharacters(in: .whitespaces))).start() }
    }

    private func wait() async {
        guard let code else { return }
        let client = Trakt(login: TraktLogin(clientID: id.trimmingCharacters(in: .whitespaces), clientSecret: secret.trimmingCharacters(in: .whitespaces)))
        while Date() < code.expires {
            try? await Task.sleep(nanoseconds: UInt64(code.interval * 1_000_000_000))
            if Task.isCancelled { return }
            do {
                guard var login = try await client.poll(code) else { continue }
                login.user = (try? await Trakt(login: login).user()) ?? "Connected"
                app.setTrakt(login)
                self.code = nil
                run { message = try await app.syncTrakt() }
                return
            } catch let e as EngineError where !e.message.contains("internet") && !e.message.contains("not responding") {
                message = e.message
                self.code = nil
                return
            } catch { continue }
        }
        message = "The code has expired. Start again."
        self.code = nil
    }
}

#if !STORE
struct PackagesView: View {
    @EnvironmentObject private var store: PackageStore
    @State private var link = ""
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        List {
            Section {
                TextField("Link to a vendor or package", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(busy ? "Loading…" : "Add") { add(link) }.disabled(busy || link.isEmpty)
            } footer: { Text(message.isEmpty ? "The same links as in Syncler. Only add packages from someone you trust, they run code in the app." : message) }
            Section("Installed") {
                ForEach(store.packages) { package in
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: Binding(get: { package.enabled }, set: { store.setEnabled(package, $0) })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(package.name)
                                Text(package.type.capitalized + (package.providers.isEmpty ? "" : " · \(package.providers.count) sources") + (package.needsAppToken == true ? " · may need Syncler's key" : "")).font(.caption).foregroundStyle(Theme.dim)
                            }
                        }
                        ForEach(package.accounts) { account in
                            NavigationLink { PackageAccountView(package: package, account: account) } label: {
                                Label(account.name + (store.secret(package, account) == nil ? " · sign in" : " · signed in"), systemImage: "key.fill").font(.footnote)
                            }
                        }
                    }
                    .swipeActions { Button("Remove", role: .destructive) { store.remove(package) } }
                }
                Button("Check for updates") {
                    busy = true
                    Task {
                        let n = await store.updateAll()
                        message = n == 0 ? "No newer versions." : "\(n) packages updated."
                        busy = false
                    }
                }
                .disabled(busy)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ink)
        .navigationTitle("Packages")
    }

    private func add(_ address: String) {
        busy = true
        message = ""
        Task {
            do {
                switch try await store.add(link: address) {
                case .installed(let name): message = "\(name) is installed."
                case .vendor(let name, let entries):
                    guard !entries.isEmpty else { throw EngineError("\(name) contains no packages") }
                    message = "Installing \(entries.count) packages from \(name)…"
                    let result = await store.addAll(entries)
                    message = "\(result.done.count) of \(entries.count) packages from \(name) installed." + (result.failed.isEmpty ? "" : "\n\nThese failed:\n" + result.failed.joined(separator: "\n"))
                }
            } catch {
                message = "Failed: \(error.localizedDescription)"
                store.add(log: "error", "\(address): \(error.localizedDescription)")
            }
            busy = false
        }
    }
}

private struct PackageAccountView: View {
    @EnvironmentObject private var store: PackageStore
    @Environment(\.dismiss) private var dismiss
    let package: InstalledPackage
    let account: PackageAccount
    @State private var token = ""
    @State private var user = ""
    @State private var password = ""
    var body: some View {
        Form {
            Section {
                if account.type == "basic" {
                    TextField("Username", text: $user).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $password)
                } else { SecureField("Key", text: $token) }
                Button("Save") {
                    store.setSecret(package, account, account.type == "basic" ? AccountSecret(username: user, password: password) : AccountSecret(token: token))
                    dismiss()
                }
                .disabled(account.type == "basic" ? user.isEmpty : token.isEmpty)
                if store.secret(package, account) != nil { Button("Sign out", role: .destructive) { store.setSecret(package, account, nil); dismiss() } }
            } footer: {
                Text(account.allowedDomains.isEmpty ? "Your details are given to the package \(package.name), which decides where they are sent. Only continue if you trust it." : "Sent to \(account.allowedDomains.joined(separator: ", ")) by the package \(package.name).")
            }
        }
        .navigationTitle(account.name)
    }
}
#endif

private struct AddonsView: View {
    @EnvironmentObject private var app: AppModel
    @State private var link = ""
    @State private var message = ""
    @State private var busy = false
    var body: some View {
        List {
            Section {
                TextField("Link to manifest.json", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(busy ? "Loading…" : "Add") {
                    busy = true
                    Task {
                        do { message = "\(try await app.addAddon(link)) was added."; link = "" } catch { message = error.localizedDescription }
                        busy = false
                    }
                }
                .disabled(busy || link.isEmpty)
            } footer: { Text(message.isEmpty ? "Stremio addons that provide sources or subtitles." : message) }
            Section {
                ForEach(app.addons) { addon in
                    Toggle(isOn: Binding(get: { addon.enabled }, set: { app.setAddon(addon, enabled: $0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(addon.name)
                            Text([addon.streams ? "Sources" : nil, addon.subtitles ? "Subtitles" : nil].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(Theme.dim)
                        }
                    }
                    .swipeActions { Button("Remove", role: .destructive) { app.removeAddon(addon) } }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ink)
        .navigationTitle("Addons")
    }
}

private struct LogView: View {
    @EnvironmentObject private var store: PackageStore
    var body: some View {
        List(store.log.reversed()) { line in
            Text(line.text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                .foregroundStyle(line.level == "error" ? Theme.accent : line.level == "warn" ? Theme.gold : Theme.paper)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ink)
        .overlay { if store.log.isEmpty { Text("The log is empty").foregroundStyle(Theme.dim) } }
        .navigationTitle("Log")
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button("Clear") { store.clearLog() }
                ShareLink(item: store.logText)
            }
        }
    }
}
