import SwiftUI

struct ExploreView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.horizontalSizeClass) private var width
    @State private var text = ""
    @State private var films = true
    @State private var series = true
    @State private var animated = false
    @State private var genre: String?
    @State private var lists: [Kind: [Title]] = [:]
    @State private var finished: Set<Kind> = []
    @State private var loading = false
    @State private var error: String?

    private var query: String { text.trimmingCharacters(in: .whitespaces) }
    private var kinds: [Kind] { (films ? [.movie] : []) + (series ? [.series] : []) }
    private var chosenGenre: String? { animated ? "Animation" : genre }
    private var key: String { "\(films)|\(series)|\(chosenGenre ?? "")|\(animated)|\(query)" }
    /// Films and series take turns, so neither hides the other.
    private var titles: [Title] {
        let all = kinds.map { lists[$0] ?? [] }
        return (0..<(all.map(\.count).max() ?? 0)).flatMap { i in all.compactMap { $0.indices.contains(i) ? $0[i] : nil } }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if width == .regular {
                        HStack(spacing: 16) { switches; SearchBox(text: $text, prompt: "Sök film eller serie") }.padding(.horizontal, 28)
                    } else {
                        VStack(alignment: .leading, spacing: 14) { SearchBox(text: $text, prompt: "Sök film eller serie"); switches }.padding(.horizontal, 16)
                    }
                    if query.isEmpty && !animated { genres }
                    if let error { Message(icon: "wifi.slash", heading: "Det gick inte att hämta", text: error, button: "Försök igen") { Task { await reload() } } }
                    else if kinds.isEmpty { Message(icon: "film.stack", heading: "Inget valt", text: "Slå på filmer eller serier.") }
                    else if titles.isEmpty && !loading { Message(icon: "magnifyingglass", heading: "Inga träffar", text: "Prova originaltiteln, till exempel den engelska.") }
                    PosterGrid(titles: titles) { Task { await more() } }
                    if loading { ProgressView().frame(maxWidth: .infinity).padding() }
                }
                .padding(.vertical, 16).padding(.top, width == .regular ? 76 : 0)
            }
            .movesDock()
            .background(Theme.ink)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Title.self) { DetailView(start: $0) }
            .scrollDismissesKeyboard(.immediately)
        }
        .task(id: key) {
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 350_000_000) }
            if !Task.isCancelled { await reload() }
        }
    }

    private var switches: some View {
        HStack(spacing: 8) {
            toggle("Filmer", films) { films.toggle() }
            toggle("Serier", series) { series.toggle() }
            toggle("Animerat", animated) { animated.toggle() }
        }
    }

    private func toggle(_ label: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if on { Image(systemName: "checkmark").font(.footnote.bold()) }
                Text(label).font(.subheadline.weight(.semibold)).fixedSize()
            }
            .foregroundStyle(Theme.paper).padding(.horizontal, 16).frame(minHeight: 46)
            .liquidGlass(in: Capsule(), tint: on ? Theme.accent : nil)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var genres: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Alla", nil)
                ForEach(Catalog.genres.filter { $0 != "Animation" }, id: \.self) { chip(Catalog.swedish[$0] ?? $0, $0) }
            }
            .padding(.horizontal, width == .regular ? 28 : 16)
        }
    }

    private func chip(_ label: String, _ value: String?) -> some View {
        Button { genre = value } label: {
            Text(label).font(.subheadline.weight(.medium)).padding(.horizontal, 14).frame(minHeight: 38)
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
        var new: [Kind: [Title]] = [:]
        var problem: String?
        for kind in kinds {
            do {
                var found = query.isEmpty ? try await app.catalog.list(kind, .popular, genre: chosenGenre) : try await app.catalog.search(query, kind)
                // Search results sometimes come without genres. Those are kept rather than guessed away.
                if animated && !query.isEmpty { found = found.filter { $0.genres.isEmpty || $0.genres.contains("Animation") } }
                new[kind] = found
            } catch { problem = error.localizedDescription }
        }
        guard asked == key, !Task.isCancelled else { return }
        lists = new
        finished = query.isEmpty ? [] : Set(Kind.allCases)
        error = new.isEmpty ? problem : nil
        loading = false
    }

    private func more() async {
        guard !loading else { return }
        let asked = key
        loading = true
        for kind in kinds where !finished.contains(kind) {
            let old = lists[kind] ?? []
            let new = (try? await app.catalog.list(kind, .popular, genre: chosenGenre, skip: old.count)) ?? []
            guard asked == key else { return }
            let have = Set(old.map(\.id)), fresh = new.filter { !have.contains($0.id) }
            lists[kind] = old + fresh
            if fresh.isEmpty { finished.insert(kind) }
        }
        loading = false
    }
}

struct ListView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.horizontalSizeClass) private var width
    @State private var kind: Kind?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PageTitle(name: "Min lista").padding(.horizontal, width == .regular ? 28 : 16)
                    if app.library.watchlist.isEmpty {
                        Message(icon: "bookmark", heading: "Listan är tom", text: "Håll in en affisch, eller öppna en titel, för att lägga den här.").padding(.top, 60)
                    } else {
                        Picker("Visa", selection: $kind) {
                            Text("Allt").tag(Kind?.none)
                            ForEach(Kind.allCases) { Text($0.label).tag(Kind?.some($0)) }
                        }
                        .pickerStyle(.segmented).frame(maxWidth: 420).padding(.horizontal, width == .regular ? 28 : 16)
                        PosterGrid(titles: app.library.watchlist.filter { kind == nil || $0.kind == kind })
                    }
                }
                .padding(.vertical, 20)
            }
            .movesDock()
            .background(Theme.ink)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Title.self) { DetailView(start: $0) }
        }
    }
}
