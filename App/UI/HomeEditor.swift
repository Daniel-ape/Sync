import SwiftUI

/// Build your own Home: add rows, name them, put them in order.
struct HomeEditor: View {
    @EnvironmentObject private var app: AppModel
    @State private var mode = EditMode.inactive
    @State private var renaming: HomeEntry?
    @State private var name = ""
    @State private var resetting = false

    var body: some View {
        List {
            Section("Lägg till en rad") {
                NavigationLink { TraktRows() } label: { source("Trakt", "Topplistor, för dig och egna listor", "arrow.triangle.2.circlepath") }
                NavigationLink { TMDBRows() } label: { source("TMDB", "Trender, streamingtjänster, genrer och listor", "film.stack") }
                NavigationLink { GenreRows() } label: { source("Genrer", "Populärt, nytt och bäst betyg", "theatermasks") }
                NavigationLink { AddonRows() } label: { source("Stremio-tillägg", "Kataloger från ett tillägg", "puzzlepiece") }
                NavigationLink { OwnRows() } label: { source("Eget", "Min lista och det du tittar på", "bookmark") }
            }
            Section {
                ForEach(app.preferences.home) { row in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name)
                            Text(row.origin == .library || app.reaches(row) ? row.from : "\(row.from), inte ansluten").font(.caption).foregroundStyle(Theme.dim)
                        }
                        Spacer()
                        Button { name = row.name; renaming = row } label: { Image(systemName: "pencil").frame(width: 44, height: 44) }
                            .buttonStyle(.borderless).accessibilityLabel("Byt namn på \(row.name)")
                    }
                }
                .onMove { app.preferences.home.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { app.preferences.home.remove(atOffsets: $0) }
            } header: { Text("Dina rader") } footer: { Text("Tryck på Ordna för att flytta eller ta bort. Du kan också svepa en rad åt vänster.") }
            Section { Button("Återställ startsidan", role: .destructive) { resetting = true } }
        }
        .environment(\.editMode, $mode)
        .scrollContentBackground(.hidden)
        .background(Theme.ink)
        .navigationTitle("Rader på Hem")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(mode == .active ? "Klart" : "Ordna") { withAnimation { mode = mode == .active ? .inactive : .active } } } }
        .alert("Byt namn på raden", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Namn", text: $name)
            Button("Avbryt", role: .cancel) {}
            Button("Spara") { rename() }
        }
        .confirmationDialog("Återställ till raderna från början?", isPresented: $resetting, titleVisibility: .visible) {
            Button("Återställ", role: .destructive) { app.preferences.homeRows = nil; app.preferences.hiddenRows = [] }
        } message: { Text("Dina egna rader tas bort från Hem.") }
    }

    private func source(_ name: String, _ text: String, _ icon: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) { Text(name); Text(text).font(.caption).foregroundStyle(Theme.dim) }
        } icon: { Image(systemName: icon) }
    }

    private func rename() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let renaming, !clean.isEmpty, let i = app.preferences.home.firstIndex(where: { $0.id == renaming.id }) else { return }
        app.preferences.home[i].name = clean
    }
}

/// A row that can be added or taken away again with one tap.
private struct AddLine: View {
    @EnvironmentObject private var app: AppModel
    let row: HomeEntry
    var body: some View {
        let on = app.preferences.home.contains { $0.id == row.id }
        Button {
            if on { app.preferences.home.removeAll { $0.id == row.id } } else { app.preferences.home.append(row) }
        } label: {
            HStack {
                Text(row.name).foregroundStyle(Theme.paper)
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "plus.circle").font(.title3).foregroundStyle(on ? Theme.accent : Theme.dim)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(on ? "Visas på Hem" : "Visas inte")
    }
}

private struct RowPage<C: View>: View {
    let name: String
    @ViewBuilder let content: () -> C
    var body: some View {
        List { content() }.scrollContentBackground(.hidden).background(Theme.ink).navigationTitle(name)
    }
}

/// Paste the address of a list on Trakt or TMDB.
private struct LinkSection: View {
    @EnvironmentObject private var app: AppModel
    let origin: HomeEntry.Origin
    let hint: String
    @State private var link = ""
    @State private var message = ""
    var body: some View {
        Section {
            TextField("Länk till en lista", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Lägg till listan") { add() }.disabled(link.isEmpty)
        } header: { Text("Lista från en länk") } footer: { Text(message.isEmpty ? hint : message) }
    }
    private func add() {
        guard let row = HomeEntry.link(link), row.origin == origin else { message = "Länken går inte till en lista. " + hint; return }
        if !app.preferences.home.contains(where: { $0.id == row.id }) { app.preferences.home.append(row) }
        message = "\(row.name) är tillagd längst ner på Hem."
        link = ""
    }
}

struct TraktRows: View {
    @EnvironmentObject private var app: AppModel
    @State private var lists: [TraktCatalog] = []
    @State private var loading = false
    @State private var problem: String?
    var body: some View {
        RowPage(name: "Trakt") {
            if app.trakt?.isConnected != true {
                Section { NavigationLink { TraktView() } label: { Text("Anslut Trakt") } } footer: { Text("Raderna visas när Trakt är anslutet.") }
            }
            Section("Kataloger") { ForEach(TraktCatalog.standard) { AddLine(row: .trakt($0)) } }
            if app.trakt?.isConnected == true {
                Section("Dina och gillade listor") {
                    if loading { ProgressView() }
                    ForEach(lists) { AddLine(row: .trakt($0)) }
                    if !loading && lists.isEmpty { Text(problem ?? "Du har inga listor på Trakt.").foregroundStyle(Theme.dim) }
                }
            }
            LinkSection(origin: .trakt, hint: "Till exempel trakt.tv/users/namn/lists/listans-namn, med https:// först.")
        }
        .task(id: app.trakt?.isConnected) {
            guard app.trakt?.isConnected == true else { return }
            loading = true
            do { lists = try await app.traktLists(); problem = nil } catch { problem = error.localizedDescription }
            loading = false
        }
    }
}

struct TMDBRows: View {
    @EnvironmentObject private var app: AppModel
    @State private var key = ""
    @State private var message = ""
    @State private var busy = false
    @State private var kind = Kind.series
    @State private var services: [HomeEntry] = []
    @State private var genres: [HomeEntry] = []
    var body: some View {
        RowPage(name: "TMDB") {
            if app.hasTMDB {
                Section("Topplistor") { ForEach(TMDB.standard) { AddLine(row: $0) } }
                Section {
                    Picker("Visa", selection: $kind) { ForEach(Kind.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                    if !message.isEmpty { Text(message).foregroundStyle(Theme.dim) }
                }
                Section("Streamingtjänster") { ForEach(services) { AddLine(row: $0) } }
                Section("Genrer") { ForEach(genres) { AddLine(row: $0) } }
                LinkSection(origin: .tmdb, hint: "Till exempel https://www.themoviedb.org/list/123.")
                Section { Button("Koppla från TMDB", role: .destructive) { Task { try? await app.setTMDB(nil) } } }
            } else {
                Section {
                    SecureField("API-nyckel", text: $key)
                    Button(busy ? "Kontrollerar…" : "Anslut") { connect() }.disabled(busy || key.isEmpty)
                } footer: { Text(message.isEmpty ? "Nyckeln är gratis. Skapa ett konto på TMDB, öppna API under inställningarna och kopiera nyckeln hit. Den sparas bara på den här enheten." : message) }
                Section { Link("Hämta nyckel på TMDB", destination: URL(string: "https://www.themoviedb.org/settings/api")!) }
            }
        }
        .task(id: "\(app.hasTMDB) \(kind.rawValue)") { await load() }
    }
    private func connect() {
        busy = true
        Task {
            do { try await app.setTMDB(key); key = ""; message = "" } catch { message = error.localizedDescription }
            busy = false
        }
    }
    private func load() async {
        guard let client = app.tmdb else { return }
        let region = Locale.current.region?.identifier ?? "FI", asked = kind
        do {
            let s = try await client.services(asked, region: region), g = try await client.genres(asked)
            guard asked == kind else { return }
            (services, genres, message) = (s, g, "")
        } catch { if !Task.isCancelled { message = error.localizedDescription } }
    }
}

private struct GenreRows: View {
    @State private var kind = Kind.series
    var body: some View {
        RowPage(name: "Genrer") {
            Section { Picker("Visa", selection: $kind) { ForEach(Kind.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented) }
            Section("Topplistor") { ForEach(HomeEntry.lists.filter { $0.kind == kind && $0.path.hasSuffix("|") }) { AddLine(row: $0) } }
            Section("Genrer") {
                ForEach(Catalog.genres, id: \.self) { g in AddLine(row: .catalog("\(Catalog.swedish[g] ?? g): \(kind.label.lowercased())", kind, .popular, g)) }
            }
        }
    }
}

private struct AddonRows: View {
    @EnvironmentObject private var app: AppModel
    @State private var link = ""
    @State private var found: [HomeEntry] = []
    @State private var message = ""
    @State private var busy = false
    var body: some View {
        RowPage(name: "Stremio-tillägg") {
            Section {
                TextField("Länk till manifest.json", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(busy ? "Hämtar…" : "Visa kataloger") { fetch(link) }.disabled(busy || link.isEmpty)
            } footer: { Text(message.isEmpty ? "Bara katalogen används. Tillägget läggs inte till som källa." : message) }
            if !app.addons.isEmpty {
                Section("Tillägg du redan har") { ForEach(app.addons) { a in Button(a.name) { fetch(a.base) }.disabled(busy) } }
            }
            if !found.isEmpty { Section("Kataloger") { ForEach(found) { AddLine(row: $0) } } }
        }
    }
    private func fetch(_ address: String) {
        busy = true
        Task {
            do {
                found = try await AddonClient().catalogs(address)
                message = found.isEmpty ? "Tillägget har inga kataloger som kan visas." : ""
            } catch { found = []; message = error.localizedDescription }
            busy = false
        }
    }
}

private struct OwnRows: View {
    var body: some View { RowPage(name: "Eget") { Section { ForEach(HomeEntry.library) { AddLine(row: $0) } } } }
}
