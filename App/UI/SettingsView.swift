import SwiftUI
import UniformTypeIdentifiers

/// Every page under Settings.
enum SettingsPage: Hashable {
    /// The page to come back to after the app has been drawn anew in other colours.
    static var back: SettingsPage?

    case addons, packages, filters, service(Service), trakt, tmdb, ratings, playback, subtitles, rows, theme, look, storage, backup, log, about

    var name: String {
        switch self {
        case .addons: return "Addons"
        case .packages: return "Packages"
        case .filters: return "Filters and sorting"
        case .service(let s): return s.name
        case .trakt: return "Trakt"
        case .tmdb: return "TMDB"
        case .ratings: return "Ratings"
        case .playback: return "Playback"
        case .subtitles: return "Subtitles and audio"
        case .rows: return "Home rows"
        case .theme: return "Theme"
        case .look: return "Screen and posters"
        case .storage: return "Storage and history"
        case .backup: return "Backup"
        case .log: return "Log"
        case .about: return "About Sync"
        }
    }
    var icon: String {
        switch self {
        case .addons: return "puzzlepiece.fill"
        case .packages: return "shippingbox.fill"
        case .filters: return "line.3.horizontal.decrease"
        case .service: return "bolt.fill"
        case .trakt: return "arrow.triangle.2.circlepath"
        case .tmdb: return "film.stack.fill"
        case .ratings: return "star.fill"
        case .playback: return "play.fill"
        case .subtitles: return "captions.bubble.fill"
        case .rows: return "square.stack.fill"
        case .theme: return "paintpalette.fill"
        case .look: return "rectangle.portrait.fill"
        case .storage: return "internaldrive.fill"
        case .backup: return "externaldrive.fill"
        case .log: return "text.alignleft"
        case .about: return "info"
        }
    }
    @MainActor @ViewBuilder var page: some View {
        switch self {
        case .addons: AddonsView()
        case .packages: PackagesView()
        case .filters: SourceSettings()
        case .service(let s): ServiceView(service: s)
        case .trakt: TraktView()
        case .tmdb: TMDBRows()
        case .ratings: RatingsView()
        case .playback: PlaybackSettings()
        case .subtitles: SubtitleSettings()
        case .rows: HomeEditor()
        case .theme: ThemeSettings()
        case .look: LookSettings()
        case .storage: StorageSettings()
        case .backup: BackupView()
        case .log: LogView()
        case .about: AboutView()
        }
    }
}

/// A list of pages. On an iPad lying down the list stays to the left and the chosen page opens beside it.
struct SettingsView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var dock: DockState
    @EnvironmentObject private var store: PackageStore
    @Environment(\.horizontalSizeClass) private var width
    @State private var chosen = SettingsPage.back ?? .addons
    @State private var path = SettingsPage.back.map { NavigationPath([$0]) } ?? NavigationPath()
    var switchProfile: () -> Void = {}

    var body: some View {
        GeometryReader { g in
            if width == .regular && g.size.width >= 950 { columns(g.size.width) } else { single }
        }
        .background(Theme.ink)
        .onAppear { SettingsPage.back = nil }
    }

    private var single: some View {
        NavigationStack(path: $path) {
            List {
                PageTitle(name: "Settings").listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                profile(58)
                sections { p in
                    NavigationLink(value: p) { line(p) }.listRowBackground(Theme.panel)
                }
            }
            .navigationDestination(for: SettingsPage.self) { p in
                p.page.scrollContentBackground(.hidden)
                    .readableRows()
                    .background(Theme.ink)
                    .navigationBarTitleDisplayMode(.inline)
                    .withoutDock().toolbar(.visible, for: .navigationBar)
            }
            .movesDock()
            .scrollContentBackground(.hidden)
            .readableRows()
            .background(Theme.ink)
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func columns(_ room: CGFloat) -> some View {
        HStack(spacing: 0) {
            List {
                Text("Settings").font(Theme.display(44)).foregroundStyle(Theme.paper).accessibilityAddTraits(.isHeader)
                    .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                profile(46)
                sections { p in
                    Button { chosen = p } label: { line(p).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .listRowBackground(p == chosen ? Theme.raised : Theme.panel)
                        .accessibilityAddTraits(p == chosen ? .isSelected : [])
                }
            }
            .scrollContentBackground(.hidden)
            .frame(width: min(max(room * 0.36, 360), 430))
            Rectangle().fill(Theme.line).frame(width: 1).ignoresSafeArea(edges: .bottom)
            // A new stack for each page, so that going back never leads to another one.
            NavigationStack {
                chosen.page.scrollContentBackground(.hidden)
                    .background(Theme.ink)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar(.visible, for: .navigationBar)
            }
            .id(chosen)
            .frame(maxWidth: .infinity)
        }
        // Both columns begin below the dock, which stays put on this page.
        .padding(.top, 62)
        .onAppear { dock.set(false) }
    }

    private func profile(_ size: CGFloat) -> some View {
        Rows {
            Button(action: switchProfile) {
                HStack(spacing: 14) {
                    ProfileMark(profile: app.profile, size: size)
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
    }

    @ViewBuilder private func sections<R: View>(@ViewBuilder _ row: @escaping (SettingsPage) -> R) -> some View {
        Section("Sources") { row(.addons); row(.packages); row(.filters) }
        Section("Cloud services") {
            // The connected ones first.
            ForEach(Service.allCases.filter(app.services.contains) + Service.allCases.filter { !app.services.contains($0) }) { row(.service($0)) }
        }
        Section("Accounts") { row(.trakt); row(.tmdb); row(.ratings) }
        Section("Watching") { row(.playback); row(.subtitles) }
        Section("Appearance") { row(.theme); row(.rows); row(.look) }
        Section("App") { row(.storage); row(.backup); row(.log); row(.about) }
    }

    private func value(_ p: SettingsPage) -> String {
        switch p {
        case .addons: let n = app.addons.filter(\.enabled).count; return n == 0 ? "None yet" : "\(n) on"
        case .packages: let n = store.packages.filter(\.enabled).count; return n == 0 ? "None yet" : "\(n) on"
        case .filters: return app.preferences.maxHeight == 2160 ? "Up to 4K" : "Up to \(app.preferences.maxHeight)p"
        case .service, .tmdb: return inUse(p) ? "Connected" : "Not connected"
        case .ratings: return inUse(p) ? "All sites" : "IMDb only"
        case .trakt: return inUse(p) ? app.trakt?.user ?? "Connected" : "Not connected"
        case .playback: return app.preferences.autoPlay ? "Starts right away" : "Shows sources"
        case .subtitles: return app.preferences.autoSubtitles ? Language.all.first { $0.0 == app.preferences.subtitleLanguage }?.1 ?? "" : "Off"
        case .rows: return "\(app.preferences.home.count) rows"
        case .theme: return Theme.palette.name
        case .look: return ["portrait": "Locked portrait", "landscape": "Locked landscape"][app.preferences.rotation] ?? "Follows device"
        case .about: return AboutView.version
        case .storage, .backup, .log: return ""
        }
    }
    private func inUse(_ p: SettingsPage) -> Bool {
        switch p {
        case .addons: return app.addons.contains { $0.enabled }
        case .packages: return store.packages.contains { $0.enabled }
        case .service(let s): return app.services.contains(s)
        case .trakt: return app.trakt?.isConnected == true
        case .tmdb: return app.hasTMDB
        case .ratings: return app.hasMDBList
        default: return true
        }
    }

    /// A line with an icon tile: red when it is in use, grey when nothing is connected.
    private func line(_ p: SettingsPage) -> some View {
        HStack(spacing: 14) {
            Image(systemName: p.icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(inUse(p) ? Theme.on : Theme.paper)
                .frame(width: 32, height: 32)
                .background(inUse(p) ? Theme.fill : Theme.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            Text(p.name).foregroundStyle(Theme.paper).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 12)
            Text(value(p)).font(.subheadline).foregroundStyle(Theme.dim).lineLimit(1)
        }
        .padding(.vertical, 3)
    }
}

/// The key that opens up scores from more sites than IMDb.
private struct RatingsView: View {
    @EnvironmentObject private var app: AppModel
    @State private var key = ""
    @State private var message = ""
    @State private var busy = false
    var body: some View {
        List {
            if app.hasMDBList {
                Rows { Label("Connected to MDBList", systemImage: "checkmark.circle.fill") } footer: { Text("Movies and series show scores from IMDb, Rotten Tomatoes, Metacritic, Letterboxd, TMDB and Trakt, when the site has one.") }
                Rows { Button("Disconnect", role: .destructive) { Task { try? await app.setMDBList(nil) } } }
            } else {
                Rows {
                    SecureField("API key", text: $key)
                    Button(busy ? "Checking…" : "Connect") { connect() }.disabled(busy || key.isEmpty)
                } footer: { Text(message.isEmpty ? "IMDb scores and votes always show. For Rotten Tomatoes, Metacritic and Letterboxd too, create a free MDBList account, open Preferences, find API Access and copy the key here. It is stored only on this device." : message) }
                Rows { Link("Get a key from MDBList", destination: URL(string: "https://mdblist.com/preferences/")!) }
            }
            Rows { Text(IMDbData.credit).font(.footnote).foregroundStyle(Theme.dim) }
        }
        .scrollContentBackground(.hidden).background(Theme.ink).navigationTitle("Ratings")
    }
    private func connect() {
        busy = true
        Task {
            do { try await app.setMDBList(key); key = ""; message = "" } catch { message = error.localizedDescription }
            busy = false
        }
    }
}

private struct AboutView: View {
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
    var body: some View {
        List {
            Section {
                VStack(spacing: 14) {
                    SyncLogo(height: 44)
                    Text("Version \(Self.version)").font(.footnote.monospacedDigit()).foregroundStyle(Theme.dim)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 20)
            }
            .listRowBackground(Color.clear)
            Rows { Text("Sync contains no movies or series. You choose your own sources and are responsible for them being legal.") }
            Rows { Text("Titles come from Cinemeta, and from Trakt and TMDB if you connect them. This product uses the TMDB API but is not endorsed or certified by TMDB. Subtitles come from OpenSubtitles.") }
            Rows { Text(IMDbData.credit) }
        }
        .font(.subheadline).foregroundStyle(Theme.paper)
        .navigationTitle("About Sync")
    }
}

private struct PlaybackSettings: View {
    @EnvironmentObject private var app: AppModel
    var body: some View {
        Form {
            Rows {
                Picker("When you tap Play", selection: $app.preferences.autoPlay) { Text("Show sources").tag(false); Text("Start best source").tag(true) }
                Toggle("Resume where you left off", isOn: $app.preferences.resume)
                Toggle("Play next episode automatically", isOn: $app.preferences.autoNext)
                Toggle("Skip intros automatically", isOn: $app.preferences.skipIntro)
                Toggle("Look for sources in advance", isOn: $app.preferences.prefetch)
            } footer: { Text("Looking in advance means the search starts when you open a movie or series, before you tap Play.") }
            Rows {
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
            Rows("Sorting") {
                Picker("Show first", selection: $app.preferences.sortBy) { Text("Best quality").tag("best"); Text("Largest file").tag("large"); Text("Smallest file").tag("small"); Text("Most seeders").tag("seeders") }
            }
            Rows("Quality") {
                Picker("Highest", selection: $app.preferences.maxHeight) { Text("4K").tag(2160); Text("1080p").tag(1080); Text("720p").tag(720) }
                Picker("Lowest", selection: $app.preferences.minHeight) { Text("All").tag(0); Text("720p").tag(720); Text("1080p").tag(1080) }
                Picker("Largest file", selection: $app.preferences.maxGB) { Text("No limit").tag(0); ForEach([2, 5, 10, 20, 40, 80], id: \.self) { Text("\($0) GB").tag($0) } }
            }
            Rows("Hide") {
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
            Rows("Subtitles") {
                Toggle("Turn on automatically", isOn: $app.preferences.autoSubtitles)
                Picker("Language", selection: $app.preferences.subtitleLanguage) { ForEach(Language.all, id: \.0) { Text($0.1).tag($0.0) } }
                Picker("Size", selection: $app.preferences.subtitleSize) { Text("Small").tag(20); Text("Normal").tag(16); Text("Large").tag(12); Text("Extra large").tag(9) }
                Picker("Position", selection: $app.preferences.subtitleLift) { ForEach(SubtitlePlace.all, id: \.lift) { Text($0.name).tag($0.lift) } }
            }
            Rows("Audio") {
                Picker("Language", selection: $app.preferences.audioLanguage) { Text("File default").tag(""); ForEach(Language.all, id: \.0) { Text($0.1).tag($0.0) } }
            }
        }
        .navigationTitle("Subtitles and audio")
    }
}

private struct ThemeSettings: View {
    @EnvironmentObject private var app: AppModel
    var body: some View {
        List {
            Rows {
                ForEach(Palette.all) { p in
                    let on = p.id == Theme.palette.id
                    Button {
                        guard !on else { return }
                        SettingsPage.back = .theme
                        app.preferences.theme = p.id
                    } label: {
                        HStack(spacing: 16) {
                            preview(p)
                            Text(p.name).font(.body.weight(.medium)).foregroundStyle(Theme.paper)
                            Spacer()
                            if on { Image(systemName: "checkmark").font(.body.weight(.bold)).foregroundStyle(Theme.accent) }
                        }
                        .padding(.vertical, 5).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            } footer: { Text("A theme changes only the colors. Each profile has its own. Dark OLED uses only black, white and gray.") }
        }
        .navigationTitle("Theme")
    }
    /// The app in miniature: a button, a line of text and two cards.
    private func preview(_ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Capsule().fill(LinearGradient(colors: [Color(hex: p.fill), Color(hex: p.fillEnd)], startPoint: .top, endPoint: .bottom)).frame(width: 34, height: 11)
                Circle().fill(Color(hex: p.accent)).frame(width: 9, height: 9)
            }
            Capsule().fill(Color(hex: p.dim)).frame(width: 46, height: 4)
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 3).fill(Color(hex: p.panel)).frame(width: 30, height: 15)
                RoundedRectangle(cornerRadius: 3).fill(Color(hex: p.raised)).frame(width: 30, height: 15)
            }
        }
        .padding(8).frame(width: 84, height: 60, alignment: .leading)
        .background(Color(hex: p.ink), in: RoundedRectangle(cornerRadius: 10, style: .continuous)).hairline(10)
        .accessibilityHidden(true)
    }
}

private struct LookSettings: View {
    @EnvironmentObject private var app: AppModel
    var body: some View {
        Form {
            Rows {
                Picker("Poster style", selection: $app.preferences.posterStyle) { Text("Portrait").tag("standing"); Text("Landscape").tag("lying") }
                Picker("Poster size", selection: $app.preferences.posterSize) { Text("Small").tag("small"); Text("Medium").tag("medium"); Text("Large").tag("large") }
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
            Rows {
                HStack { Text("Saved images"); Spacer(); Text(ByteCountFormatter.string(fromByteCount: Int64(used), countStyle: .file)).foregroundStyle(Theme.dim) }
                Button("Clear images") { URLCache.shared.removeAllCachedResponses(); used = 0 }
            }
            Rows {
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
            Rows {
                if let file { ShareLink("Save backup", item: file) }
                Button(file == nil ? "Create backup" : "Create a new backup") {
                    do { file = try app.makeBackup(); message = "" } catch { message = error.localizedDescription }
                }
            } footer: { Text("Profiles, lists, history, settings, and addon links. Keys and sign-ins are not included. Links may contain your own keys, so don't share the file.") }
            Rows {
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
                Rows { Text(message.isEmpty ? "Connected" : message); Button("Disconnect", role: .destructive) { app.disconnect(service); message = "" } }
            } else {
                Rows {
                    SecureField("API key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(busy ? "Checking…" : "Connect") { connect() }.disabled(busy || key.isEmpty)
                } footer: { Text(message.isEmpty ? "The key is stored in the device's keychain and is only sent to \(service.name)." : message) }
                if let url = URL(string: service.keyPage) { Rows { Link("Get your key from \(service.name)", destination: url) } }
            }
            if !service.canCheckCache { Rows { Text("\(service.name) can't say in advance which sources are ready. The app tries them one by one.").font(.footnote).foregroundStyle(Theme.dim) } }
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
                Rows {
                    Button(busy ? "Syncing…" : "Sync now") { run { message = try await app.syncTrakt() } }.disabled(busy)
                    Button("Disconnect", role: .destructive) { app.setTrakt(nil); message = "" }
                } footer: { Text(message.isEmpty ? "What you watch and add to your list is sent to Trakt automatically." : message) }
                Rows { NavigationLink { TraktRows() } label: { Text("Add Trakt rows to Home") } }
            } else if let code {
                Rows("Enter the code on Trakt") {
                    Text(code.userCode).font(.system(.largeTitle, design: .monospaced).bold()).frame(maxWidth: .infinity).textSelection(.enabled)
                    Button("Copy the code and open Trakt") { UIPasteboard.general.string = code.userCode; if let url = URL(string: code.page) { openURL(url) } }
                }
                Rows { HStack { ProgressView(); Text(message.isEmpty ? "Waiting for your approval" : message) } }
            } else {
                Rows {
                    TextField("Client ID", text: $id).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Client Secret", text: $secret)
                    Button("Connect") { connect() }.disabled(busy || id.isEmpty || secret.isEmpty)
                } footer: { Text(message.isEmpty ? "Create your own app on Trakt, it takes a minute. Enter urn:ietf:wg:oauth:2.0:oob as the Redirect URI. Then copy the Client ID and Client Secret here." : message) }
                Rows { Link("Create an app on Trakt", destination: URL(string: "https://trakt.tv/oauth/applications/new")!) }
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

struct PackagesView: View {
    @EnvironmentObject private var store: PackageStore
    @State private var link = ""
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        List {
            Rows {
                TextField("Link to a vendor or package", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(busy ? "Loading…" : "Add") { add(link) }.disabled(busy || link.isEmpty)
            } footer: { Text(message.isEmpty ? "The same links as in Syncler. Only add packages from someone you trust, they run code in the app." : message) }
            Rows("Installed") {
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
            Rows {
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

private struct AddonsView: View {
    @EnvironmentObject private var app: AppModel
    @State private var link = ""
    @State private var message = ""
    @State private var busy = false
    var body: some View {
        List {
            Rows {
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
            Rows {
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
    @EnvironmentObject private var log: PackageStore
    var body: some View {
        List(log.log.reversed()) { line in
            Text(line.text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                .foregroundStyle(line.level == "error" ? Theme.accent : line.level == "warn" ? Theme.gold : Theme.paper)
                .listRowBackground(Theme.panel)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ink)
        .overlay { if log.log.isEmpty { Text("The log is empty").foregroundStyle(Theme.dim) } }
        .navigationTitle("Log")
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button("Clear") { log.clearLog() }
                ShareLink(item: log.logText)
            }
        }
    }
}
