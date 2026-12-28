import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var app: AppModel
    @State private var rows: [(Shelf, [Title])] = []
    @State private var trending: [(String, [Title])] = []
    @State private var error: String?
    @State private var resume: Target?
    @Environment(\.horizontalSizeClass) private var width
    let openSettings: () -> Void
    var switchProfile: () -> Void = {}

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if width == .regular { WideHero(titles: featured) { resume = $0 } }
                    else if let first = featured.first { Hero(title: first) }
                    if app.services.isEmpty && !rows.isEmpty { setup }
                    ContinueRow(heading: "Serier du tittar på", items: app.library.continueWatching.filter { $0.target.title.kind == .series }) { resume = $0 }
                    ContinueRow(heading: "Filmer du tittar på", items: app.library.continueWatching.filter { $0.target.title.kind == .movie }) { resume = $0 }
                    PosterRow(heading: "Min lista", titles: Array(app.library.watchlist.prefix(20)))
                    ForEach(trending, id: \.0) { PosterRow(heading: $0.0, titles: $0.1) }
                    ForEach(rows, id: \.0) { PosterRow(heading: $0.0.name, titles: $0.1, shelf: $0.0) }
                    if rows.isEmpty {
                        if let error {
                            Message(icon: "wifi.slash", heading: "Katalogen laddades inte", text: error, button: "Försök igen") { Task { await load() } }.padding(.top, 120)
                        } else {
                            ProgressView().frame(maxWidth: .infinity).padding(.top, 260)
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .ignoresSafeArea(edges: rows.isEmpty ? [] : .top)
            .background(Theme.ink)
            .overlay(alignment: .topTrailing) {
                if width != .regular { Button(action: switchProfile) { ProfileMark(profile: app.profile, size: 36) }
                    .frame(width: 48, height: 48).padding(.trailing, 12).accessibilityLabel("Byt profil, \(app.profile.name)") }
            }
            .refreshable { await load() }
            .navigationDestination(for: Title.self) { DetailView(start: $0) }
            .navigationDestination(for: Shelf.self) { ShelfView(shelf: $0) }
            .toolbar(.hidden, for: .navigationBar)
        }
        .task { if rows.isEmpty { await load() } }
        .task(id: app.trakt?.clientID) { await loadTrending() }
        .onChange(of: app.preferences.hiddenRows) { _ in Task { await load() } }
        .fullScreenCover(item: $resume) { SourcesView(target: $0, auto: app.preferences.autoPlay) }
    }

    /// Two popular films and two popular series, taking turns.
    private var featured: [Title] {
        let lists = rows.prefix(2).map { $0.1.filter { $0.background != nil }.prefix(2) }
        return (0..<2).flatMap { i in lists.compactMap { $0.count > i ? $0[$0.startIndex + i] : nil } }
    }

    private var setup: some View {
        Button(action: openSettings) {
            HStack(spacing: 12) {
                Image(systemName: "bolt.fill").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Anslut din debrid-tjänst").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paper)
                    Text("Behövs för de flesta källor.").font(.caption).foregroundStyle(Theme.dim)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Theme.dim)
            }
            .padding(14)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private func loadTrending() async {
        guard let login = app.trakt else { trending = []; return }
        let client = Trakt(login: login)
        var new: [(String, [Title])] = []
        if let shows = try? await client.trending(.series), !shows.isEmpty { new.append(("Serier alla tittar på nu", shows)) }
        if let films = try? await client.trending(.movie), !films.isEmpty { new.append(("Filmer alla tittar på nu", films)) }
        if !Task.isCancelled { trending = new }
    }

    private func load() async {
        error = nil
        let year = String(Calendar.current.component(.year, from: Date()))
        let wanted = Shelf.home(year: year).filter { !app.preferences.hiddenRows.contains($0.name) }
        let catalog = app.catalog
        var done: [Int: [Title]] = [:]
        var problem: String?
        let fresh = rows.isEmpty
        await withTaskGroup(of: (Int, Result<[Title], Error>).self) { group in
            for (i, w) in wanted.enumerated() {
                group.addTask {
                    do { return (i, .success(try await catalog.list(w.kind, w.list, genre: w.genre))) } catch { return (i, .failure(error)) }
                }
            }
            for await (i, result) in group {
                switch result {
                case .success(let titles):
                    done[i] = Array(titles.prefix(30))
                    // Show what has arrived, in the right order, while the rest loads.
                    if fresh { rows = wanted.indices.compactMap { n in done[n].flatMap { $0.isEmpty ? nil : (wanted[n], $0) } } }
                case .failure(let e): problem = e.localizedDescription
                }
            }
        }
        var new: [(Shelf, [Title])] = []
        for (i, w) in wanted.enumerated() { if let titles = done[i], !titles.isEmpty { new.append((w, titles)) } }
        if !new.isEmpty { rows = new } else { error = problem ?? "Inga titlar kom tillbaka." }
    }
}

/// iPad: one large title, and small posters to switch between.
private struct WideHero: View {
    @EnvironmentObject private var app: AppModel
    let titles: [Title]
    let play: (Target) -> Void
    @State private var index = 0
    private let turn = Timer.publish(every: 9, on: .main, in: .common).autoconnect()
    private var title: Title? { titles.indices.contains(index) ? titles[index] : titles.first }
    var body: some View {
        if let title {
            Color.clear.frame(height: 620)
                .background { Picture(address: title.background).id(title.id) }
                .clipped()
                .overlay { LinearGradient(colors: [Theme.ink.opacity(0.85), .clear], startPoint: .leading, endPoint: .trailing) }
                .overlay { LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: Theme.ink, location: 1)], startPoint: .top, endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 14) {
                        TitleArt(title: title, size: 56).frame(maxWidth: 380, maxHeight: 150, alignment: .leading)
                        FactLine(title: title)
                        if let text = title.overview { Text(text).foregroundStyle(Theme.paper.opacity(0.88)).lineLimit(3) }
                        HStack(spacing: 10) {
                            if title.kind == .movie { Button { play(Target(title: title)) } label: { Label("Spela", systemImage: "play.fill") }.buttonStyle(MainButton()) }
                            NavigationLink(value: title) { Text(title.kind == .movie ? "Mer" : "Visa avsnitt") }.buttonStyle(MainButton(filled: title.kind == .series))
                        }
                    }
                    .frame(maxWidth: 430, alignment: .leading)
                    .padding(.leading, 24)
                }
                .overlay(alignment: .bottomTrailing) {
                    HStack(spacing: 10) {
                        ForEach(Array(titles.enumerated()), id: \.element.id) { i, t in
                            Button { withAnimation(.easeOut(duration: 0.25)) { index = i } } label: {
                                Poster(title: t).frame(width: 92)
                                    .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.paper.opacity(i == index ? 1 : 0), lineWidth: 3) }
                            }
                            .buttonStyle(.plain).accessibilityLabel("Visa \(t.name)")
                        }
                    }
                    .padding(.trailing, 24)
                }
                .onReceive(turn) { _ in if !titles.isEmpty { withAnimation(.easeOut(duration: 0.5)) { index = (index + 1) % titles.count } } }
        }
    }
}

private struct Hero: View {
    let title: Title
    var body: some View {
        NavigationLink(value: title) {
            Color.clear
                .frame(height: 460)
                .background { Picture(address: title.background) }
                .clipped()
                .overlay { LinearGradient(stops: [.init(color: Theme.ink.opacity(0.5), location: 0), .init(color: .clear, location: 0.25), .init(color: Theme.ink, location: 1)], startPoint: .top, endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 8) {
                        TitleArt(title: title, size: 40).frame(maxWidth: 260, maxHeight: 100, alignment: .leading)
                        FactLine(title: title)
                        if let text = title.overview { Text(text).font(.subheadline).foregroundStyle(Theme.paper.opacity(0.85)).lineLimit(2).multilineTextAlignment(.leading) }
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: 560, alignment: .leading)
                }
        }
        .buttonStyle(.plain)
    }
}

struct TitleArt: View {
    let title: Title
    let size: CGFloat
    var body: some View {
        AsyncImage(url: title.logo.flatMap(Web.url)) { phase in
            if let image = phase.image { image.resizable().aspectRatio(contentMode: .fit).accessibilityLabel(title.name) } else {
                Text(title.name).font(Theme.display(size)).foregroundStyle(Theme.paper).multilineTextAlignment(.leading).minimumScaleFactor(0.6)
            }
        }
    }
}

struct FactLine: View {
    let title: Title
    var body: some View {
        HStack(spacing: 10) {
            if let rating = title.rating { Label(rating, systemImage: "star.fill").labelStyle(.titleAndIcon).foregroundStyle(Theme.gold) }
            ForEach([title.year, title.runtime, title.genres.first.map { Catalog.swedish[$0] ?? $0 }].compactMap { $0 }, id: \.self) { Text($0) }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(Theme.paper.opacity(0.8))
        .lineLimit(1)
    }
}

struct ContinueRow: View {
    @EnvironmentObject private var app: AppModel
    let heading: String
    let items: [Progress]
    let play: (Target) -> Void
    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(heading).font(Theme.display(22)).foregroundStyle(Theme.paper).padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(items) { item in
                            Button { play(item.target) } label: { ContinueCard(item: item) }.buttonStyle(.plain)
                                .contextMenu { Button("Ta bort härifrån", role: .destructive) { app.removeFromContinue(item) } }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .frame(height: 176)
            }
        }
    }
}

struct ContinueCard: View {
    let item: Progress
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .frame(width: 216, height: 122)
                .background { ZStack { Theme.panel; Picture(address: item.target.episode?.thumbnail ?? item.target.title.background) } }
                .overlay { Image(systemName: "play.fill").font(.title2).foregroundStyle(.white).shadow(radius: 6) }
                .overlay(alignment: .bottom) { if item.fraction > 0 { Bar(value: item.fraction).padding(8) } }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(item.target.title.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paper).lineLimit(1)
            Text(item.target.episode != nil && item.position == 0 ? "Nästa: \(item.target.label)" : item.target.label).font(.caption).foregroundStyle(Theme.dim).lineLimit(1)
        }
        .frame(width: 216, alignment: .leading)
    }
}

extension Shelf {
    /// Every row Home can show, in order. The names are also what the settings remember.
    static func home(year: String) -> [Shelf] {
        func row(_ name: String, _ kind: Kind, _ list: Catalog.List = .popular, _ genre: String? = nil) -> Shelf { Shelf(name: name, kind: kind, list: list, genre: genre) }
        return [row("Populära serier", .series), row("Populära filmer", .movie), row("Nya serier", .series, .new, year), row("Nya filmer", .movie, .new, year),
                row("Populära serier med bäst betyg", .series, .rated), row("Populära filmer med bäst betyg", .movie, .rated),
                row("Action", .movie, .popular, "Action"), row("Kriminalserier", .series, .popular, "Crime"), row("Komedi", .movie, .popular, "Comedy"),
                row("Sci-fi", .movie, .popular, "Sci-Fi"), row("Thriller", .movie, .popular, "Thriller"), row("Skräck", .movie, .popular, "Horror"),
                row("Familj", .movie, .popular, "Family"), row("Animerade serier", .series, .popular, "Animation"), row("Dokumentärer", .movie, .popular, "Documentary")]
    }
}
