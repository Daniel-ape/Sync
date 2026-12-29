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
                        HStack(spacing: 16) { switches; SearchBox(text: $text, prompt: "Search movies and series") }.padding(.horizontal, 28)
                    } else {
                        VStack(alignment: .leading, spacing: 14) { SearchBox(text: $text, prompt: "Search movies and series"); switches }.padding(.horizontal, 16)
                    }
                    if query.isEmpty && !app.preferences.searches.isEmpty { recent }
                    if query.isEmpty && !animated { genres }
                    if let error { Message(icon: "wifi.slash", heading: "Could not load", text: error, button: "Try again") { Task { await reload() } } }
                    else if kinds.isEmpty { Message(icon: "film.stack", heading: "Nothing selected", text: "Turn on movies or series.") }
                    else if titles.isEmpty && !loading { Message(icon: "magnifyingglass", heading: "No results", text: "Try the original title.") }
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
            // A search that stays on screen for a while is worth remembering.
            guard query.count > 2, !titles.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if !Task.isCancelled { app.preferences.searches = RecentSearches.add(query, to: app.preferences.searches) }
        }
    }

    private var recent: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(app.preferences.searches, id: \.self) { old in
                    Button { text = old } label: {
                        Label(old, systemImage: "clock.arrow.circlepath").font(.subheadline.weight(.medium)).lineLimit(1).padding(.horizontal, 14).frame(minHeight: 38)
                            .foregroundStyle(Theme.paper).background(Theme.panel, in: Capsule())
                    }
                    .buttonStyle(Press())
                }
                Button("Clear") { app.preferences.searches = [] }.font(.subheadline.weight(.medium)).frame(minHeight: 38).padding(.horizontal, 6)
            }
            .pageSides()
        }
    }

    private var switches: some View {
        HStack(spacing: 8) {
            toggle("Movies", films) { films.toggle() }
            toggle("Series", series) { series.toggle() }
            toggle("Animated", animated) { animated.toggle() }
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
        .buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var genres: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", nil)
                ForEach(Catalog.genres.filter { $0 != "Animation" }, id: \.self) { chip($0, $0) }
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
        .buttonStyle(Press())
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
    @State private var kind: Kind?
    @State private var unseen = false
    private var titles: [Title] {
        let list = app.library.watchlist.filter { (kind == nil || $0.kind == kind) && !(unseen && app.library.watched.contains($0.id)) }
        return ListOrder.sort(list, app.preferences.listOrder)
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PageHeader(name: "My list", detail: app.library.watchlist.isEmpty ? "" : titles.count == 1 ? "1 title" : "\(titles.count) titles") {
                        if !app.library.watchlist.isEmpty {
                            Menu {
                                Picker("Sort", selection: $app.preferences.listOrder) { ForEach(ListOrder.allCases) { Text($0.name).tag($0.rawValue) } }
                                Toggle("Hide watched movies", isOn: $unseen)
                            } label: { SortIcon() }
                        }
                    }
                    .pageSides()
                    if app.library.watchlist.isEmpty {
                        Message(icon: "bookmark", heading: "Your list is empty", text: "Hold a poster, or open a title, to add it here.").padding(.top, 60)
                    } else {
                        Picker("Show", selection: $kind) {
                            Text("Everything").tag(Kind?.none)
                            ForEach(Kind.allCases) { Text($0.label).tag(Kind?.some($0)) }
                        }
                        .pickerStyle(.segmented).frame(maxWidth: 420).pageSides()
                        if titles.isEmpty { Text("Nothing here with these choices.").foregroundStyle(Theme.dim).pageSides() }
                        PosterGrid(titles: titles)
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
