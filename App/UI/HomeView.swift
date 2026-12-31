import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var app: AppModel
    @State private var loaded: [String: [Title]] = [:]
    @State private var owner = ""
    @State private var finished = false
    @State private var editing = false
    @State private var error: String?
    @State private var resume: Target?
    @State private var read = Date()
    @Environment(\.scenePhase) private var phase
    @State private var path = NavigationPath()
    @Environment(\.horizontalSizeClass) private var width
    let openSettings: () -> Void
    var switchProfile: () -> Void = {}

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                // Lazy: rows further down wait with their pictures until you get there.
                LazyVStack(alignment: .leading, spacing: 10) {
                    if width == .regular { WideHero(titles: featured) }
                    else if let first = featured.first { Hero(title: first) }
                    if app.services.isEmpty && !loaded.isEmpty && !app.profile.isKids { setup }
                    if finished || !loaded.isEmpty {
                        if featured.isEmpty { Color.clear.frame(height: 90) }
                        ForEach(app.homeRows) { row($0) }
                    }
                    if loaded.isEmpty {
                        if let error {
                            Message(icon: "wifi.slash", heading: "The catalog did not load", text: error, button: "Try again") { Task { await load(again: true) } }.padding(.top, 120)
                        } else if !finished {
                            HomeSkeleton().transition(.opacity)
                        }
                    }
                    if (finished || !loaded.isEmpty) && !app.profile.isKids {
                        Button { editing = true } label: { Label("Customize Home", systemImage: "slider.horizontal.3") }
                            .buttonStyle(MainButton(filled: false)).frame(maxWidth: 340).frame(maxWidth: .infinity).padding(.top, loaded.isEmpty ? 160 : 8)
                    }
                }
                .padding(.bottom, 24)
            }
            .movesDock()
            .ignoresSafeArea(edges: .top)
            .background(Theme.ink)
            .overlay(alignment: .topTrailing) {
                if width != .regular { Button(action: switchProfile) { ProfileMark(profile: app.profile, size: 36) }
                    .frame(width: 48, height: 48).padding(.trailing, 12).accessibilityLabel("Switch profile, \(app.profile.name)") }
            }
            .refreshable { await load(again: true) }
            .navigationDestination(for: Title.self) { DetailView(start: $0) }
            .navigationDestination(for: HomeEntry.self) { ShelfView(shelf: $0) }
            .toolbar(.hidden, for: .navigationBar)
        }
        .backToStart(.home, $path)
        .task(id: key) { await load(again: false) }
        .onChange(of: phase) { new in
            // Back after some hours: fresh lists, while the old ones stay on screen.
            if new == .active, finished, Date().timeIntervalSince(read) > 3 * 3600 { Task { await load(again: true) } }
        }
        .sheet(isPresented: $editing) {
            NavigationStack { HomeEditor().toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { editing = false } } } }
        }
        .fullScreenCover(item: $resume) { SourcesView(target: $0, auto: app.preferences.autoPlay) }
    }

    @ViewBuilder private func row(_ entry: HomeEntry) -> some View {
        if entry.origin != .library {
            PosterRow(heading: entry.name, titles: Array((loaded[entry.id] ?? []).prefix(30)), shelf: entry)
        } else if entry.path == "continue" {
            ContinueRow(heading: entry.name, items: app.library.continueWatching.filter { $0.target.title.kind == entry.kind && app.allows($0.target.title) }) { resume = $0 }
        } else {
            PosterRow(heading: entry.name, titles: Array(app.library.watchlist.filter(app.allows).prefix(20)))
        }
    }

    /// Films and series from the top rows, taking turns. The ordinary catalog first, since it has text and logos.
    private var featured: [Title] {
        let home = app.homeRows, entries = home.filter { $0.origin == .catalog } + home.filter { $0.origin != .catalog }
        let lists = Kind.allCases.reversed().map { kind in
            entries.lazy.map { (loaded[$0.id] ?? []).filter { $0.kind == kind && $0.background != nil }.prefix(3) }.first { !$0.isEmpty } ?? []
        }
        return (0..<3).flatMap { i in lists.compactMap { $0.count > i ? $0[$0.startIndex + i] : nil } }
    }

    private var setup: some View {
        Button(action: openSettings) {
            HStack(spacing: 12) {
                Image(systemName: "bolt.fill").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect your debrid service").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paper)
                    Text("Needed for most sources.").font(.caption).foregroundStyle(Theme.dim)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Theme.dim)
            }
            .padding(14)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(Press())
        .pageSides()
    }

    private var key: String { ([app.profile.id, "\(app.trakt?.isConnected == true)", "\(app.hasTMDB)"] + app.homeRows.map(\.id)).joined(separator: " ") }

    /// Fills the rows that are still empty, or all of them when asked to start again.
    private func load(again: Bool) async {
        if owner != app.profile.id { loaded = [:]; owner = app.profile.id }
        error = nil
        finished = false
        let model = app
        let wanted = app.homeRows.filter { app.reaches($0) && (again || loaded[$0.id] == nil) }
        var problem: String?
        // Three at a time: the catalog drops requests when everything is asked for at once.
        for start in stride(from: 0, to: wanted.count, by: 3) {
            await withTaskGroup(of: (HomeEntry, [Title]?, String?).self) { group in
                for entry in wanted[start..<min(start + 3, wanted.count)] {
                    group.addTask {
                        var reason: String?
                        for _ in 0..<2 {
                            do { return (entry, try await model.titles(entry), nil) } catch { reason = error.localizedDescription }
                        }
                        return (entry, nil, reason)
                    }
                }
                for await (entry, titles, reason) in group where !Task.isCancelled {
                    if let titles, !titles.isEmpty { withAnimation(.easeOut(duration: 0.3)) { loaded[entry.id] = titles } }
                    if let reason {
                        problem = reason
                        app.packages.add(log: "warn", "Home, \(entry.name): \(reason)")
                    }
                }
            }
            if Task.isCancelled { return }
        }
        finished = true
        read = Date()
        if loaded.isEmpty, !wanted.isEmpty { error = problem ?? "No titles came back." }
    }
}

/// iPad: one large title at a time. A tap opens it.
private struct WideHero: View {
    @EnvironmentObject private var app: AppModel
    let titles: [Title]
    @State private var index = 0
    private var title: Title? { titles.indices.contains(index) ? titles[index] : titles.first }
    /// Which title is showing. A tap goes to another one.
    @ViewBuilder private var dots: some View {
        if titles.count > 1 {
            HStack(spacing: 2) {
                ForEach(titles.indices, id: \.self) { i in
                    Button { withAnimation(.easeInOut(duration: 0.6)) { index = i } } label: {
                        Capsule().fill(i == index ? Theme.paper : Theme.paper.opacity(0.35)).frame(width: i == index ? 24 : 8, height: 8).frame(minWidth: 20, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(Press()).accessibilityLabel(titles[i].name)
                }
            }
        }
    }
    var body: some View {
        if let title {
            NavigationLink(value: title) {
            Color.clear.frame(height: 480)
                .background { Color.clear.overlay { Picture(address: title.background, pixels: 1800).slowZoom().id(title.id).transition(.opacity) }
                    .overlay { LinearGradient(colors: [Theme.ink.opacity(0.85), .clear], startPoint: .leading, endPoint: .trailing) }
                    .overlay { LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: Theme.ink, location: 1)], startPoint: .top, endPoint: .bottom) }
                    .clipped().stretchy(480) }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 14) {
                        TitleArt(title: title, size: 46).frame(maxWidth: 320, maxHeight: 116, alignment: .leading)
                        FactLine(title: title)
                        if let text = title.overview { Text(text).font(.subheadline).foregroundStyle(Theme.paper.opacity(0.88)).lineLimit(2) }
                    }
                    .frame(maxWidth: 430, alignment: .leading)
                    .padding(.leading, 28).padding(.bottom, 18)
                    .id(title.id).transition(.opacity)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(Press(depth: 0.99))
            .overlay(alignment: .bottomTrailing) { dots.padding(.trailing, 28).padding(.bottom, 8) }
            // Starts over when you pick one yourself, and rests while the page is out of sight.
            .task(id: "\(index) \(titles.count)") {
                try? await Task.sleep(nanoseconds: 9_000_000_000)
                if !Task.isCancelled, titles.count > 1 { withAnimation(.easeInOut(duration: 0.9)) { index = (index + 1) % titles.count } }
            }
        }
    }
}

private struct Hero: View {
    let title: Title
    var body: some View {
        NavigationLink(value: title) {
            Color.clear
                .frame(height: 380)
                .background { Color.clear.overlay { Picture(address: title.background, pixels: 1800).slowZoom() }
                    .overlay { LinearGradient(stops: [.init(color: Theme.ink.opacity(0.5), location: 0), .init(color: .clear, location: 0.25), .init(color: Theme.ink, location: 1)], startPoint: .top, endPoint: .bottom) }
                    .clipped().stretchy(380) }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 8) {
                        TitleArt(title: title, size: 40).frame(maxWidth: 260, maxHeight: 100, alignment: .leading)
                        FactLine(title: title)
                        if let text = title.overview { Text(text).font(.subheadline).foregroundStyle(Theme.paper.opacity(0.85)).lineLimit(2).multilineTextAlignment(.leading) }
                    }
                    .pageSides()
                    .frame(maxWidth: 560, alignment: .leading).padding(.bottom, 12)
                }
        }
        .buttonStyle(Press())
    }
}

struct TitleArt: View {
    let title: Title
    let size: CGFloat
    var body: some View {
        Picture(address: title.logo, mode: .fit, pixels: 900, label: title.name) {
            Text(title.name).font(Theme.display(size)).foregroundStyle(Theme.paper).multilineTextAlignment(.leading).minimumScaleFactor(0.6)
        }
        // Always down in the left corner of its space, in line with the text under it.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}

struct FactLine: View {
    let title: Title
    /// Off where the scores have a row of their own.
    var star = true
    var body: some View {
        HStack(spacing: 10) {
            if star, let rating = title.rating { Label(rating, systemImage: "star.fill").labelStyle(.titleAndIcon).foregroundStyle(Theme.gold) }
            ForEach([title.year, title.runtime, title.genres.first.map { $0 }].compactMap { $0 }, id: \.self) { Text($0) }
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
    @Environment(\.horizontalSizeClass) private var width
    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(heading).font(Theme.display(22)).foregroundStyle(Theme.paper).pageSides()
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(items) { item in
                            Button { play(item.target) } label: { ContinueCard(item: item) }.buttonStyle(Press()).edgeSettle()
                                .contextMenu { Button("Remove from here", role: .destructive) { app.removeFromContinue(item) } }
                        }
                    }
                    .pageSides()
                }
                .frame(height: ContinueCard.size(width == .regular).height + 56)
            }
        }
    }
}

struct ContinueCard: View {
    let item: Progress
    @Environment(\.horizontalSizeClass) private var width
    static func size(_ wide: Bool) -> CGSize { wide ? CGSize(width: 336, height: 189) : CGSize(width: 264, height: 149) }
    var body: some View {
        let size = Self.size(width == .regular)
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .frame(width: size.width, height: size.height)
                .background { ZStack { Theme.panel; Picture(address: item.target.episode?.thumbnail ?? item.target.title.background) } }
                .overlay { Image(systemName: "play.fill").font(.title3).foregroundStyle(.white).frame(width: 54, height: 54).background(.black.opacity(0.45), in: Circle()).overlay { Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1) } }
                .overlay(alignment: .bottom) { if item.fraction > 0 { Bar(value: item.fraction).padding(8) } }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).hairline(14)
            Text(item.target.title.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paper).lineLimit(1)
            Text(item.target.episode != nil && item.position == 0 ? "Next: \(item.target.label)" : item.target.label).font(.caption).foregroundStyle(Theme.dim).lineLimit(1)
        }
        .frame(width: size.width, alignment: .leading)
    }
}
