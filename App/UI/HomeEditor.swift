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
            Section("Add a row") {
                NavigationLink { TraktRows() } label: { source("Trakt", "Top lists, picks for you and your own lists", "arrow.triangle.2.circlepath") }
                NavigationLink { TMDBRows() } label: { source("TMDB", "Trends, streaming services, genres and lists", "film.stack") }
                NavigationLink { GenreRows() } label: { source("Genres", "Popular, new and top rated", "theatermasks") }
                NavigationLink { AddonRows() } label: { source("Addons", "Catalogs from an addon", "puzzlepiece") }
                NavigationLink { OwnRows() } label: { source("Yours", "My list and what you're watching", "bookmark") }
            }
            Section {
                ForEach(app.preferences.home) { row in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name)
                            Text(row.origin == .library || app.reaches(row) ? row.from : "\(row.from), not connected").font(.caption).foregroundStyle(Theme.dim)
                        }
                        Spacer()
                        Button { name = row.name; renaming = row } label: { Image(systemName: "pencil").frame(width: 44, height: 44) }
                            .buttonStyle(.borderless).accessibilityLabel("Rename \(row.name)")
                    }
                }
                .onMove { app.preferences.home.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { app.preferences.home.remove(atOffsets: $0) }
            } header: { Text("Your rows") } footer: { Text("Tap Edit to move or remove rows. You can also swipe a row to the left.") }
            Section { Button("Reset Home", role: .destructive) { resetting = true } }
        }
        .environment(\.editMode, $mode)
        .scrollContentBackground(.hidden)
        .background(Theme.ink)
        .navigationTitle("Home rows")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(mode == .active ? "Done" : "Edit") { withAnimation { mode = mode == .active ? .inactive : .active } } } }
        .alert("Rename row", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { rename() }
        }
        .confirmationDialog("Go back to the original rows?", isPresented: $resetting, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { app.preferences.homeRows = nil; app.preferences.hiddenRows = [] }
        } message: { Text("Your own rows will be removed from Home.") }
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
        .accessibilityValue(on ? "Shown on Home" : "Not shown")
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
            TextField("Link to a list", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Add list") { add() }.disabled(link.isEmpty)
        } header: { Text("List from a link") } footer: { Text(message.isEmpty ? hint : message) }
    }
    private func add() {
        guard let row = HomeEntry.link(link), row.origin == origin else { message = "This link does not lead to a list. " + hint; return }
        if !app.preferences.home.contains(where: { $0.id == row.id }) { app.preferences.home.append(row) }
        message = "\(row.name) was added at the bottom of Home."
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
                Section { NavigationLink { TraktView() } label: { Text("Connect Trakt") } } footer: { Text("The rows appear once Trakt is connected.") }
            }
            Section("Catalogs") { ForEach(TraktCatalog.standard) { AddLine(row: .trakt($0)) } }
            if app.trakt?.isConnected == true {
                Section("Your lists and liked lists") {
                    if loading { ProgressView() }
                    ForEach(lists) { AddLine(row: .trakt($0)) }
                    if !loading && lists.isEmpty { Text(problem ?? "You have no lists on Trakt.").foregroundStyle(Theme.dim) }
                }
            }
            LinkSection(origin: .trakt, hint: "For example trakt.tv/users/name/lists/list-name, starting with https://.")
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
                Section("Top lists") { ForEach(TMDB.standard) { AddLine(row: $0) } }
                Section {
                    Picker("Show", selection: $kind) { ForEach(Kind.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                    if !message.isEmpty { Text(message).foregroundStyle(Theme.dim) }
                }
                Section("Streaming services") { ForEach(services) { AddLine(row: $0) } }
                Section("Genres") { ForEach(genres) { AddLine(row: $0) } }
                LinkSection(origin: .tmdb, hint: "For example https://www.themoviedb.org/list/123.")
                Section { Button("Disconnect TMDB", role: .destructive) { Task { try? await app.setTMDB(nil) } } }
            } else {
                Section {
                    SecureField("API key", text: $key)
                    Button(busy ? "Checking…" : "Connect") { connect() }.disabled(busy || key.isEmpty)
                } footer: { Text(message.isEmpty ? "The key is free. Create a TMDB account, open API in its settings and copy the key here. It is stored only on this device." : message) }
                Section { Link("Get a key from TMDB", destination: URL(string: "https://www.themoviedb.org/settings/api")!) }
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
        RowPage(name: "Genres") {
            Section { Picker("Show", selection: $kind) { ForEach(Kind.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented) }
            Section("Top lists") { ForEach(HomeEntry.lists.filter { $0.kind == kind && $0.path.hasSuffix("|") }) { AddLine(row: $0) } }
            Section("Genres") {
                ForEach(Catalog.genres, id: \.self) { g in AddLine(row: .catalog("\(g): \(kind.label.lowercased())", kind, .popular, g)) }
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
        RowPage(name: "Addons") {
            Section {
                TextField("Link to manifest.json", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(busy ? "Loading…" : "Show catalogs") { fetch(link) }.disabled(busy || link.isEmpty)
            } footer: { Text(message.isEmpty ? "Only the catalog is used. The addon is not added as a source." : message) }
            if !app.addons.isEmpty {
                Section("Addons you already have") { ForEach(app.addons) { a in Button(a.name) { fetch(a.base) }.disabled(busy) } }
            }
            if !found.isEmpty { Section("Catalogs") { ForEach(found) { AddLine(row: $0) } } }
        }
    }
    private func fetch(_ address: String) {
        busy = true
        Task {
            do {
                found = try await AddonClient().catalogs(address)
                message = found.isEmpty ? "This addon has no catalogs that can be shown." : ""
            } catch { found = []; message = error.localizedDescription }
            busy = false
        }
    }
}

private struct OwnRows: View {
    var body: some View { RowPage(name: "Yours") { Section { ForEach(HomeEntry.library) { AddLine(row: $0) } } } }
}
