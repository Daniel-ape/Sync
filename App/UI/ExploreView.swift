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
    /// How far the catalog has been read, per kind.
    @State private var reads: [Kind: Int] = [:]
    @State private var loading = false
    @State private var error: String?
    @State private var path = NavigationPath()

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
        NavigationStack(path: $path) {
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
        .backToStart(.explore, $path)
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
            .foregroundStyle(on ? Theme.on : Theme.paper).padding(.horizontal, 16).frame(minHeight: 46)
            .liquidGlass(in: Capsule(), tint: on ? Theme.fill : nil)
        }
        .buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var genres: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", nil)
                ForEach((app.profile.isKids ? KidsRule.genres : Catalog.genres).filter { $0 != "Animation" }, id: \.self) { chip($0, $0) }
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
        let asked = key, text = query, genre = chosenGenre, animated = animated, model = app
        loading = true
        error = nil
        var new: [Kind: [Title]] = [:]
        var problem: String?
        var read: [Kind: Int] = [:]
        await withTaskGroup(of: (Kind, [Title]?, Int, String?).self) { group in
            for kind in kinds {
                group.addTask {
                    do {
                        if text.isEmpty {
                            let page = try await model.browse(kind, genre: genre, skip: 0)
                            return (kind, page.titles, page.read, nil)
                        }
                        var found = try await model.search(text, kind)
                        // Search results sometimes come without genres. Those are kept rather than guessed away.
                        if animated { found = found.filter { $0.genres.isEmpty || $0.genres.contains("Animation") } }
                        return (kind, found, 0, nil)
                    } catch { return (kind, nil, 0, error.localizedDescription) }
                }
            }
            for await (kind, found, count, trouble) in group { if let found { new[kind] = found; read[kind] = count } else { problem = trouble } }
        }
        guard asked == key, !Task.isCancelled else { return }
        lists = new
        reads = read
        finished = text.isEmpty ? [] : Set(Kind.allCases)
        error = new.isEmpty ? problem : nil
        loading = false
        // A narrow choice in a kids profile can leave so little that there is nothing to scroll.
        if text.isEmpty, error == nil, titles.count < 12 { await more() }
    }

    private func more() async {
        guard !loading else { return }
        let asked = key
        loading = true
        for kind in kinds where !finished.contains(kind) {
            // Some pages can be all hidden or already shown, so read a few until there is something new.
            var added = 0
            for _ in 0..<6 where added < 10 && !finished.contains(kind) {
                let old = lists[kind] ?? [], from = reads[kind] ?? old.count
                // No answer is not the end of the list. The next scroll tries again.
                guard let page = try? await app.browse(kind, genre: chosenGenre, skip: from) else { break }
                guard asked == key else { return }
                let have = Set(old.map(\.id)), fresh = page.titles.filter { !have.contains($0.id) }
                lists[kind] = old + fresh
                reads[kind] = from + page.read
                added += fresh.count
                if page.read == 0 || (fresh.isEmpty && !app.profile.isKids) { finished.insert(kind) }
            }
        }
        if asked == key { loading = false }
    }
}

struct ListView: View {
    @EnvironmentObject private var app: AppModel
    @State private var kind: Kind?
    @State private var unseen = false
    @State private var path = NavigationPath()
    private var titles: [Title] {
        let list = app.library.watchlist.filter { app.allows($0) && (kind == nil || $0.kind == kind) && !(unseen && app.library.watched.contains($0.id)) }
        return ListOrder.sort(list, app.preferences.listOrder)
    }
    var body: some View {
        NavigationStack(path: $path) {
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
        .backToStart(.list, $path)
    }
}
