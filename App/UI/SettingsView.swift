import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var store: PackageStore
    var switchProfile: () -> Void = {}

    var body: some View {
        NavigationStack {
            List {
                PageTitle(name: "Inställningar").listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                Section {
                    Button(action: switchProfile) {
                        HStack(spacing: 14) {
                            ProfileMark(profile: app.profile, size: 58)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(app.profile.name).font(.title3.weight(.bold)).foregroundStyle(Theme.paper)
                                Text("Byt eller ändra profil").font(.subheadline).foregroundStyle(Theme.dim)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.dim)
                        }
                        .padding(.vertical, 6).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Section("Källor") {
                    go("Paket", "shippingbox.fill", count(store.packages.filter(\.enabled).count), on: store.packages.contains { $0.enabled }) { PackagesView() }
                    go("Stremio-tillägg", "puzzlepiece.fill", count(app.addons.filter(\.enabled).count), on: app.addons.contains { $0.enabled }) { AddonsView() }
                    go("Filter och sortering", "line.3.horizontal.decrease", app.preferences.maxHeight == 2160 ? "Upp till 4K" : "Upp till \(app.preferences.maxHeight)p") { SourceSettings() }
                }
                Section("Molntjänster") {
                    // The connected ones first.
                    ForEach(Service.allCases.filter(app.services.contains) + Service.allCases.filter { !app.services.contains($0) }) { s in
                        go(s.name, "bolt.fill", state(app.services.contains(s)), on: app.services.contains(s)) { ServiceView(service: s) }
                    }
                }
                Section("Konton") {
                    go("Trakt", "arrow.triangle.2.circlepath", app.trakt?.isConnected == true ? app.trakt?.user ?? "Ansluten" : state(false), on: app.trakt?.isConnected == true) { TraktView() }
                    go("TMDB", "film.stack.fill", state(app.hasTMDB), on: app.hasTMDB) { TMDBRows() }
                }
                Section("Titta") {
                    go("Uppspelning", "play.fill", app.preferences.autoPlay ? "Startar direkt" : "Visar källor") { PlaybackSettings() }
                    go("Undertexter och ljud", "captions.bubble.fill", app.preferences.autoSubtitles ? Language.all.first { $0.0 == app.preferences.subtitleLanguage }?.1 ?? "" : "Av") { SubtitleSettings() }
                }
                Section("Utseende") {
                    go("Rader på Hem", "square.stack.fill", "\(app.preferences.home.count) rader") { HomeEditor() }
                    go("Skärm och affischer", "paintbrush.fill", ["portrait": "Låst stående", "landscape": "Låst liggande"][app.preferences.rotation] ?? "Följer enheten") { LookSettings() }
                }
                Section("Appen") {
                    go("Lagring och historik", "internaldrive.fill") { StorageSettings() }
                    go("Säkerhetskopia", "externaldrive.fill") { BackupView() }
                    go("Logg", "text.alignleft") { LogView() }
                }
                Section {
                    VStack(spacing: 12) {
                        SyncLogo(height: 34)
                        Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")").font(.footnote.monospacedDigit()).foregroundStyle(Theme.dim)
                        Text("Sync innehåller inga filmer eller serier. Du väljer själv källor och ansvarar för att de är lagliga. Titlar kommer från Cinemeta, och från Trakt och TMDB om du ansluter dem. Sync använder TMDB:s API men är varken godkänt eller certifierat av TMDB. Undertexter kommer från OpenSubtitles.")
                            .font(.caption).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                }
                .listRowBackground(Color.clear)
            }
            .movesDock()
            .scrollContentBackground(.hidden)
            .frame(maxWidth: 760).frame(maxWidth: .infinity)
            .background(Theme.ink)
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func count(_ n: Int) -> String { n == 0 ? "Inga än" : "\(n) på" }
    private func state(_ on: Bool) -> String { on ? "Ansluten" : "Inte ansluten" }

    /// A line with an icon tile: red when it is in use, grey when nothing is connected.
    private func go<D: View>(_ name: String, _ icon: String, _ value: String = "", on: Bool = true, @ViewBuilder _ page: @escaping () -> D) -> some View {
        NavigationLink {
            page().scrollContentBackground(.hidden)
                .frame(maxWidth: 760).frame(maxWidth: .infinity)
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
                Picker("När du trycker Spela", selection: $app.preferences.autoPlay) { Text("Visa källor").tag(false); Text("Starta bästa källan").tag(true) }
                Toggle("Fortsätt där du slutade", isOn: $app.preferences.resume)
                Toggle("Spela nästa avsnitt automatiskt", isOn: $app.preferences.autoNext)
                Toggle("Leta källor i förväg", isOn: $app.preferences.prefetch)
            } footer: { Text("Leta i förväg betyder att sökningen börjar när du öppnar en film eller serie, innan du trycker Spela.") }
            Section {
                Picker("Hoppa framåt och bakåt", selection: $app.preferences.skip) { ForEach([10, 15, 30, 60], id: \.self) { Text("\($0) sekunder").tag($0) } }
                Picker("Hastighet", selection: $app.preferences.speed) { ForEach(PlaybackSpeed.all, id: \.self) { Text(PlaybackSpeed.label($0)).tag($0) } }
                Picker("Spelare", selection: $app.preferences.externalPlayer) { Text("Inbyggd").tag("none"); ForEach(ExternalPlayer.allCases) { Text($0.name).tag($0.rawValue) } }
            } footer: { Text("Externa spelare måste vara installerade. Då sparas inte var du slutade.") }
        }
        .navigationTitle("Uppspelning")
    }
}

private struct SourceSettings: View {
    @EnvironmentObject private var app: AppModel
    var body: some View {
        Form {
            Section("Sortering") {
                Picker("Visa först", selection: $app.preferences.sortBy) { Text("Bäst kvalitet").tag("best"); Text("Störst fil").tag("large"); Text("Minst fil").tag("small"); Text("Flest seeders").tag("seeders") }
            }
            Section("Kvalitet") {
                Picker("Högsta", selection: $app.preferences.maxHeight) { Text("4K").tag(2160); Text("1080p").tag(1080); Text("720p").tag(720) }
                Picker("Lägsta", selection: $app.preferences.minHeight) { Text("Alla").tag(0); Text("720p").tag(720); Text("1080p").tag(1080) }
                Picker("Största fil", selection: $app.preferences.maxGB) { Text("Ingen gräns").tag(0); ForEach([2, 5, 10, 20, 40, 80], id: \.self) { Text("\($0) GB").tag($0) } }
            }
            Section("Dölj") {
                Toggle("Biokopior", isOn: $app.preferences.hideCam)
                Toggle("HDR och Dolby Vision", isOn: $app.preferences.hideHDR)
                Toggle("HEVC (x265)", isOn: $app.preferences.hideHEVC)
                Toggle("Källor som inte är klara", isOn: $app.preferences.onlyCached)
            }
        }
        .navigationTitle("Filter och sortering")
    }
}

private struct SubtitleSettings: View {
    @EnvironmentObject private var app: AppModel
    var body: some View {
        Form {
            Section("Undertexter") {
                Toggle("Slå på automatiskt", isOn: $app.preferences.autoSubtitles)
                Picker("Språk", selection: $app.preferences.subtitleLanguage) { ForEach(Language.all, id: \.0) { Text($0.1).tag($0.0) } }
                Picker("Storlek", selection: $app.preferences.subtitleSize) { Text("Liten").tag(20); Text("Normal").tag(16); Text("Stor").tag(12); Text("Mycket stor").tag(9) }
            }
            Section("Ljud") {
                Picker("Språk", selection: $app.preferences.audioLanguage) { Text("Filens eget val").tag(""); ForEach(Language.all, id: \.0) { Text($0.1).tag($0.0) } }
            }
        }
        .navigationTitle("Undertexter och ljud")
    }
}

private struct LookSettings: View {
    @EnvironmentObject private var app: AppModel
    var body: some View {
        Form {
            Section {
                Picker("Affischer", selection: $app.preferences.posterSize) { Text("Små").tag("small"); Text("Mellan").tag("medium"); Text("Stora").tag("large") }
                Picker("Skärmen", selection: $app.preferences.rotation) { Text("Låst stående").tag("portrait"); Text("Låst liggande").tag("landscape"); Text("Följer enheten").tag("free") }
                Picker("Öppna appen på", selection: $app.preferences.startPage) { ForEach(Page.allCases) { Text($0.name).tag($0.rawValue) } }
            } footer: { Text("Filmer spelas alltid liggande. På vissa iPad-versioner kan systemet vrida appen ändå.") }
        }
        .navigationTitle("Skärm och affischer")
    }
}

private struct StorageSettings: View {
    @EnvironmentObject private var app: AppModel
    @State private var used = URLCache.shared.currentDiskUsage
    @State private var asking = false
    var body: some View {
        Form {
            Section {
                HStack { Text("Sparade bilder"); Spacer(); Text(ByteCountFormatter.string(fromByteCount: Int64(used), countStyle: .file)).foregroundStyle(Theme.dim) }
                Button("Rensa bilder") { URLCache.shared.removeAllCachedResponses(); used = 0 }
            }
            Section {
                Button("Rensa historiken för \(app.profile.name)", role: .destructive) { asking = true }
            } footer: { Text("Min lista behålls. Trakt ändras inte.") }
        }
        .navigationTitle("Lagring och historik")
        .confirmationDialog("Rensa allt du sett och påbörjat?", isPresented: $asking, titleVisibility: .visible) {
            Button("Rensa", role: .destructive) { app.clearHistory() }
        } message: { Text("Det går inte att ångra.") }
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
                if let file { ShareLink("Spara kopian", item: file) }
                Button(file == nil ? "Skapa kopia" : "Skapa en ny kopia") {
                    do { file = try app.makeBackup(); message = "" } catch { message = error.localizedDescription }
                }
            } footer: { Text("Profiler, listor, historik, inställningar, tillägg och paketlänkar. Nycklar och inloggningar följer inte med. Länkar till tillägg och paket kan innehålla egna nycklar, så dela inte filen.") }
            Section {
                Button(busy ? "Återställer…" : "Återställ från fil") { choosing = true }.disabled(busy)
            } footer: { Text(message) }
        }
        .navigationTitle("Säkerhetskopia")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let allowed = url.startAccessingSecurityScopedResource()
            defer { if allowed { url.stopAccessingSecurityScopedResource() } }
            picked = try? Data(contentsOf: url)
            if picked == nil { message = "Filen gick inte att läsa." }
        }
        .confirmationDialog("Ersätta allt som finns i appen nu?", isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }), titleVisibility: .visible) {
            Button("Ersätt", role: .destructive) { if let picked { restore(picked) } }
        } message: { Text("Profiler, listor och historik byts ut mot dem i filen.") }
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
                Section { Text(message.isEmpty ? "Ansluten" : message); Button("Koppla från", role: .destructive) { app.disconnect(service); message = "" } }
            } else {
                Section {
                    SecureField("API-nyckel", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(busy ? "Kontrollerar…" : "Anslut") { connect() }.disabled(busy || key.isEmpty)
                } footer: { Text(message.isEmpty ? "Nyckeln sparas i telefonens nyckelring och skickas bara till \(service.name)." : message) }
                if let url = URL(string: service.keyPage) { Section { Link("Hämta nyckeln hos \(service.name)", destination: url) } }
            }
            if !service.canCheckCache { Section { Text("\(service.name) kan inte säga i förväg vilka källor som är klara. Appen provar dem i tur och ordning.").font(.footnote).foregroundStyle(Theme.dim) } }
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
                    Button(busy ? "Synkar…" : "Synka nu") { run { message = try await app.syncTrakt() } }.disabled(busy)
                    Button("Koppla från", role: .destructive) { app.setTrakt(nil); message = "" }
                } footer: { Text(message.isEmpty ? "Det du ser och lägger i listan skickas till Trakt automatiskt." : message) }
                Section { NavigationLink { TraktRows() } label: { Text("Lägg till Trakt-rader på Hem") } }
            } else if let code {
                Section("Skriv koden på Trakt") {
                    Text(code.userCode).font(.system(.largeTitle, design: .monospaced).bold()).frame(maxWidth: .infinity).textSelection(.enabled)
                    Button("Kopiera koden och öppna Trakt") { UIPasteboard.general.string = code.userCode; if let url = URL(string: code.page) { openURL(url) } }
                }
                Section { HStack { ProgressView(); Text(message.isEmpty ? "Väntar på att du godkänner" : message) } }
            } else {
                Section {
                    TextField("Client ID", text: $id).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Client Secret", text: $secret)
                    Button("Anslut") { connect() }.disabled(busy || id.isEmpty || secret.isEmpty)
                } footer: { Text(message.isEmpty ? "Skapa en egen app på Trakt, det tar en minut. Skriv urn:ietf:wg:oauth:2.0:oob som Redirect URI. Kopiera sedan Client ID och Client Secret hit." : message) }
                Section { Link("Skapa app på Trakt", destination: URL(string: "https://trakt.tv/oauth/applications/new")!) }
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
                login.user = (try? await Trakt(login: login).user()) ?? "Ansluten"
                app.setTrakt(login)
                self.code = nil
                run { message = try await app.syncTrakt() }
                return
            } catch let e as EngineError where !e.message.contains("internet") && !e.message.contains("svarar inte") {
                message = e.message
                self.code = nil
                return
            } catch { continue }
        }
        message = "Koden har gått ut. Börja om."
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
            Section {
                TextField("Länk till vendor eller paket", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(busy ? "Hämtar…" : "Lägg till") { add(link) }.disabled(busy || link.isEmpty)
            } footer: { Text(message.isEmpty ? "Samma länkar som i Syncler. Lägg bara till paket från någon du litar på, de kör kod i appen." : message) }
            Section("Installerade") {
                ForEach(store.packages) { package in
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: Binding(get: { package.enabled }, set: { store.setEnabled(package, $0) })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(package.name)
                                Text(package.type.capitalized + (package.providers.isEmpty ? "" : " · \(package.providers.count) källor") + (package.needsAppToken == true ? " · kan kräva Synclers nyckel" : "")).font(.caption).foregroundStyle(Theme.dim)
                            }
                        }
                        ForEach(package.accounts) { account in
                            NavigationLink { PackageAccountView(package: package, account: account) } label: {
                                Label(account.name + (store.secret(package, account) == nil ? " · logga in" : " · inloggad"), systemImage: "key.fill").font(.footnote)
                            }
                        }
                    }
                    .swipeActions { Button("Ta bort", role: .destructive) { store.remove(package) } }
                }
                Button("Sök efter uppdateringar") {
                    busy = true
                    Task {
                        let n = await store.updateAll()
                        message = n == 0 ? "Inga nyare versioner." : "\(n) paket uppdaterades."
                        busy = false
                    }
                }
                .disabled(busy)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ink)
        .navigationTitle("Paket")
    }

    private func add(_ address: String) {
        busy = true
        message = ""
        Task {
            do {
                switch try await store.add(link: address) {
                case .installed(let name): message = "\(name) är installerat."
                case .vendor(let name, let entries):
                    guard !entries.isEmpty else { throw EngineError("\(name) innehåller inga paket") }
                    message = "Installerar \(entries.count) paket från \(name)…"
                    let result = await store.addAll(entries)
                    message = "\(result.done.count) av \(entries.count) paket från \(name) installerades." + (result.failed.isEmpty ? "" : "\n\nDe här gick inte:\n" + result.failed.joined(separator: "\n"))
                }
            } catch {
                message = "Det gick inte: \(error.localizedDescription)"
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
                    TextField("Användarnamn", text: $user).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Lösenord", text: $password)
                } else { SecureField("Nyckel", text: $token) }
                Button("Spara") {
                    store.setSecret(package, account, account.type == "basic" ? AccountSecret(username: user, password: password) : AccountSecret(token: token))
                    dismiss()
                }
                .disabled(account.type == "basic" ? user.isEmpty : token.isEmpty)
                if store.secret(package, account) != nil { Button("Logga ut", role: .destructive) { store.setSecret(package, account, nil); dismiss() } }
            } footer: {
                Text(account.allowedDomains.isEmpty ? "Uppgifterna lämnas till paketet \(package.name), som själv väljer vart de skickas. Fortsätt bara om du litar på det." : "Skickas till \(account.allowedDomains.joined(separator: ", ")) av paketet \(package.name).")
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
            Section {
                TextField("Länk till manifest.json", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(busy ? "Hämtar…" : "Lägg till") {
                    busy = true
                    Task {
                        do { message = "\(try await app.addAddon(link)) är tillagt."; link = "" } catch { message = error.localizedDescription }
                        busy = false
                    }
                }
                .disabled(busy || link.isEmpty)
            } footer: { Text(message.isEmpty ? "Tillägg som ger källor eller undertexter." : message) }
            Section {
                ForEach(app.addons) { addon in
                    Toggle(isOn: Binding(get: { addon.enabled }, set: { app.setAddon(addon, enabled: $0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(addon.name)
                            Text([addon.streams ? "Källor" : nil, addon.subtitles ? "Undertexter" : nil].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(Theme.dim)
                        }
                    }
                    .swipeActions { Button("Ta bort", role: .destructive) { app.removeAddon(addon) } }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ink)
        .navigationTitle("Stremio-tillägg")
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
        .overlay { if store.log.isEmpty { Text("Loggen är tom").foregroundStyle(Theme.dim) } }
        .navigationTitle("Logg")
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button("Töm") { store.clearLog() }
                ShareLink(item: store.logText)
            }
        }
    }
}
