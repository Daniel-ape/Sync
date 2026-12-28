import SwiftUI

struct ExploreView: View {
    @EnvironmentObject private var app: AppModel
    @State private var text = ""
    @State private var kind = Kind.movie
    @State private var genre: String?
    @State private var titles: [Title] = []
    @State private var loading = false
    @State private var atEnd = false
    @State private var error: String?

    private var query: String { text.trimmingCharacters(in: .whitespaces) }
    private var key: String { "\(kind.rawValue)|\(genre ?? "")|\(query)" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Picker("Typ", selection: $kind) { ForEach(Kind.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented).padding(.horizontal, 16)
                    if query.isEmpty { genres }
                    if let error { Message(icon: "wifi.slash", heading: "Det gick inte att hämta", text: error, button: "Försök igen") { Task { await reload() } } }
                    else if titles.isEmpty && !loading && !query.isEmpty { Message(icon: "magnifyingglass", heading: "Inga träffar", text: "Prova originaltiteln, till exempel den engelska.") }
                    PosterGrid(titles: titles) { Task { await more() } }
                    if loading { ProgressView().padding() }
                }
                .padding(.vertical, 8)
            }
            .background(Theme.ink)
            .navigationTitle("Utforska")
            .navigationDestination(for: Title.self) { DetailView(start: $0) }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Film eller serie")
            .autocorrectionDisabled()
            .scrollDismissesKeyboard(.immediately)
        }
        .task(id: key) {
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 350_000_000) }
            if !Task.isCancelled { await reload() }
        }
    }

    private var genres: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Alla", nil)
                ForEach(Catalog.genres, id: \.self) { chip(Catalog.swedish[$0] ?? $0, $0) }
            }
            .padding(.horizontal, 16)
        }
    }

    private func chip(_ label: String, _ value: String?) -> some View {
        Button { genre = value } label: {
            Text(label).font(.subheadline.weight(.medium)).padding(.horizontal, 14).frame(minHeight: 36)
                .foregroundStyle(genre == value ? Theme.ink : Theme.paper)
                .background(genre == value ? Theme.paper : Theme.panel, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(genre == value ? .isSelected : [])
    }

    private func reload() async {
        let asked = key
        loading = true
        error = nil
        do {
            let new = query.isEmpty ? try await app.catalog.list(kind, .popular, genre: genre) : try await app.catalog.search(query, kind)
            guard asked == key else { return }
            titles = new
            atEnd = !query.isEmpty || new.isEmpty
        } catch {
            guard asked == key, !Task.isCancelled else { return }
            titles = []
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func more() async {
        guard !loading, !atEnd else { return }
        let asked = key
        loading = true
        let new = (try? await app.catalog.list(kind, .popular, genre: genre, skip: titles.count)) ?? []
        guard asked == key else { return }
        let have = Set(titles.map(\.id))
        let fresh = new.filter { !have.contains($0.id) }
        titles += fresh
        atEnd = fresh.isEmpty
        loading = false
    }
}

struct ListView: View {
    @EnvironmentObject private var app: AppModel
    @State private var kind: Kind?
    var body: some View {
        NavigationStack {
            ScrollView {
                if app.library.watchlist.isEmpty {
                    Message(icon: "bookmark", heading: "Listan är tom", text: "Tryck på bokmärket på en film eller serie så hamnar den här.").padding(.top, 100)
                } else {
                    Picker("Visa", selection: $kind) {
                        Text("Allt").tag(Kind?.none)
                        ForEach(Kind.allCases) { Text($0.label).tag(Kind?.some($0)) }
                    }
                    .pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 8)
                    PosterGrid(titles: app.library.watchlist.filter { kind == nil || $0.kind == kind })
                }
            }
            .background(Theme.ink)
            .navigationTitle("Min lista")
            .navigationDestination(for: Title.self) { DetailView(start: $0) }
        }
    }
}
