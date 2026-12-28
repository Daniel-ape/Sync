import SwiftUI

struct PlayRequest: Identifiable { var target: Target; var auto: Bool; var id: String { target.id + "\(auto)" } }

struct DetailView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.openURL) private var openURL
    let start: Title
    @State private var full: Title?
    @State private var season = 1
    @State private var play: PlayRequest?
    @State private var error: String?
    @State private var wholeText = false
    @State private var info = false
    @State private var forgetting = false
    @Environment(\.horizontalSizeClass) private var width

    private var title: Title { full ?? start }
    private var target: Target? {
        if title.kind == .movie { return Target(title: title) }
        return full.flatMap { t in app.library.upNext(t).map { Target(title: t, episode: $0) } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Color.clear.frame(height: 380)
                    .background { Picture(address: title.background) }
                    .clipped()
                    .overlay { LinearGradient(stops: [.init(color: Theme.ink.opacity(0.4), location: 0), .init(color: .clear, location: 0.3), .init(color: Theme.ink, location: 1)], startPoint: .top, endPoint: .bottom) }
                    .overlay(alignment: .bottomLeading) {
                        VStack(alignment: .leading, spacing: 10) {
                            TitleArt(title: title, size: 38).frame(maxWidth: 280, maxHeight: 110, alignment: .leading)
                            FactLine(title: title)
                        }
                        .padding(.horizontal, 16)
                    }
                if width == .regular { wide } else {
                VStack(alignment: .leading, spacing: 18) {
                    buttons
                    if let error { Text(error).font(.footnote).foregroundStyle(Theme.accent) }
                    if let text = title.overview {
                        Text(text).font(.body).foregroundStyle(Theme.paper.opacity(0.88)).lineLimit(wholeText ? nil : 4)
                            .onTapGesture { withAnimation { wholeText.toggle() } }
                    }
                    if !title.cast.isEmpty {
                        Text("Med ").foregroundColor(Theme.dim) + Text(title.cast.prefix(6).joined(separator: ", ")).foregroundColor(Theme.paper.opacity(0.88))
                    }
                    if title.kind == .series { episodes }
                    clips
                }
                .font(.subheadline)
                .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 32)
        }
        .ignoresSafeArea(edges: .top)
        .background(Theme.ink)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard full == nil else { return }
            do {
                let loaded = try await app.fullTitle(start)
                full = loaded
                season = app.library.upNext(loaded)?.season ?? loaded.seasons.first ?? 1
            } catch { self.error = error.localizedDescription }
        }
        .sheet(isPresented: $info) { InfoSheet(title: title) }
        .confirmationDialog("Glömma allt du sett av \(title.name)?", isPresented: $forgetting, titleVisibility: .visible) {
            Button("Glöm position och historik", role: .destructive) { app.forget(title) }
        } message: { Text("Gäller bara den här appen. Trakt ändras inte.") }
        .fullScreenCover(item: $play) { SourcesView(target: $0.target, auto: $0.auto) }
    }

    /// iPad: what to do on the left, episodes and clips on the right.
    private var wide: some View {
        HStack(alignment: .top, spacing: 32) {
            VStack(alignment: .leading, spacing: 18) {
                buttons
                if let error { Text(error).font(.footnote).foregroundStyle(Theme.accent) }
                if let text = title.overview { Text(text).font(.body).foregroundStyle(Theme.paper.opacity(0.88)) }
                if !title.cast.isEmpty { Text("Med " + title.cast.prefix(6).joined(separator: ", ")).foregroundStyle(Theme.dim) }
            }
            .frame(width: 330)
            VStack(alignment: .leading, spacing: 24) {
                if title.kind == .series { episodes }
                clips
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .padding(.horizontal, 24)
    }

    @ViewBuilder private var clips: some View {
        if !title.trailers.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Trailrar och klipp").font(Theme.display(24)).foregroundStyle(Theme.paper)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Array(title.trailers.prefix(8).enumerated()), id: \.element) { number, id in
                            Button { if let url = URL(string: "https://www.youtube.com/watch?v=" + id) { openURL(url) } } label: {
                                Color.clear.frame(width: 224, height: 126)
                                    .background { ZStack { Theme.panel; Picture(address: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg") } }
                                    .overlay { Image(systemName: "play.fill").font(.title2).foregroundStyle(.white).shadow(radius: 6) }
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain).accessibilityLabel("Klipp \(number + 1), öppnas på YouTube")
                        }
                    }
                }
            }
        }
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            Button { if let target { play = PlayRequest(target: target, auto: app.preferences.autoPlay) } } label: { Label(playLabel, systemImage: "play.fill") }
                .buttonStyle(MainButton()).disabled(target == nil)
            HStack(spacing: 10) {
                small(app.preferences.autoPlay ? "Källor" : "Snabbstart", app.preferences.autoPlay ? "list.bullet" : "bolt.fill") { if let target { play = PlayRequest(target: target, auto: !app.preferences.autoPlay) } }
                small("Lista", app.library.isListed(title) ? "bookmark.fill" : "bookmark", on: app.library.isListed(title)) { app.toggleList(title) }
                if title.kind == .movie {
                    let seen = app.library.watched.contains(title.id)
                    small("Sedd", seen ? "checkmark.circle.fill" : "checkmark.circle", on: seen) { app.setWatched(Target(title: title), !seen, full: title) }
                }
                small("Mer info", "info.circle") { info = true }
                Menu {
                    Button { app.toggleList(title) } label: { Label(app.library.isListed(title) ? "Ta bort från listan" : "Lägg i listan", systemImage: "bookmark") }
                    if let target { Button { app.setWatched(target, !app.library.isWatched(target), full: title) } label: { Label(target.episode.map { "Markera \($0.code) som sedd" } ?? "Ändra sedd", systemImage: "checkmark.circle") } }
                    if let item = app.library.progress[title.id] { Button { app.removeFromContinue(item) } label: { Label("Ta bort från Tittar på", systemImage: "xmark.circle") } }
                    Button(role: .destructive) { forgetting = true } label: { Label("Glöm historiken", systemImage: "trash") }
                } label: { smallLabel("Hantera", "ellipsis.circle", false) }
            }
        }
    }

    private var playLabel: String {
        guard let target else { return "Laddar…" }
        let verb = app.library.resumePoint(target) == nil ? "Spela" : "Fortsätt"
        return target.episode.map { "\(verb) \($0.code)" } ?? verb
    }

    private func small(_ label: String, _ icon: String, on: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { smallLabel(label, icon, on) }.buttonStyle(.plain)
    }

    private func smallLabel(_ label: String, _ icon: String, _ on: Bool) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(on ? Theme.accent : Theme.paper).frame(height: 22)
            Text(label).font(.caption).foregroundStyle(Theme.dim).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder private var episodes: some View {
        if let full {
            if full.seasons.isEmpty { Text("Inga avsnitt finns i katalogen än.").foregroundStyle(Theme.dim) } else {
                Menu {
                    Picker("Säsong", selection: $season) { ForEach(full.seasons, id: \.self) { Text($0 == 0 ? "Specialavsnitt" : "Säsong \($0)").tag($0) } }
                } label: {
                    HStack(spacing: 6) {
                        Text(season == 0 ? "Specialavsnitt" : "Säsong \(season)").font(Theme.display(24)).foregroundStyle(Theme.paper)
                        Image(systemName: "chevron.down").font(.footnote.bold()).foregroundStyle(Theme.dim)
                    }
                }
                let seen = app.library.isSeasonWatched(season, of: full)
                Button { app.setSeason(season, of: full, watched: !seen) } label: {
                    Label(seen ? "Hela säsongen är sedd" : "Markera säsongen som sedd", systemImage: seen ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(.subheadline.weight(.medium)).foregroundStyle(seen ? Theme.accent : Theme.dim).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                LazyVStack(spacing: 14) {
                    ForEach(full.episodes(in: season)) { e in row(Target(title: full, episode: e), e, full) }
                }
            }
        } else if error == nil { ProgressView().frame(maxWidth: .infinity).padding() }
    }

    private func row(_ target: Target, _ e: Episode, _ full: Title) -> some View {
        let seen = app.library.isWatched(target)
        let progress = app.library.progress[full.id].flatMap { $0.target.id == target.id ? $0.fraction : nil } ?? 0
        return Button { play = PlayRequest(target: target, auto: app.preferences.autoPlay) } label: {
            HStack(alignment: .top, spacing: 12) {
                Color.clear.frame(width: 132, height: 74)
                    .background { ZStack { Theme.panel; Picture(address: e.thumbnail) } }
                    .overlay(alignment: .bottom) { if progress > 0 { Bar(value: progress).padding(6) } }
                    .overlay(alignment: .topTrailing) { if seen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ready).padding(5) } }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(e.number). \(e.name)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paper).lineLimit(2)
                    if !e.isOut, let date = e.aired { Text("Kommer \(date.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(Theme.gold) }
                    if let text = e.overview { Text(text).font(.caption).foregroundStyle(Theme.dim).lineLimit(3) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .opacity(e.isOut ? 1 : 0.6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { play = PlayRequest(target: target, auto: !app.preferences.autoPlay) } label: { Label(app.preferences.autoPlay ? "Välj källa" : "Spela bästa källan direkt", systemImage: app.preferences.autoPlay ? "list.bullet" : "bolt.fill") }
            Button { app.setWatched(target, !seen, full: full) } label: { Label(seen ? "Markera som osedd" : "Markera som sedd", systemImage: "checkmark.circle") }
        }
    }
}

private struct InfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: Title
    private var facts: [(String, String)] {
        [("Premiär", title.released?.formatted(date: .long, time: .omitted) ?? title.year), ("Längd", title.runtime), ("Betyg på IMDb", title.rating),
         ("Genre", list(title.genres.map { Catalog.swedish[$0] ?? $0 })), ("Regi", list(title.directors)), ("Manus", list(title.writers)),
         ("Skådespelare", list(title.cast)), ("Land", title.country), ("Priser", title.awards)].compactMap { name, value in value.map { (name, $0) } }
    }
    private func list(_ names: [String]) -> String? { names.isEmpty ? nil : names.joined(separator: ", ") }
    var body: some View {
        NavigationStack {
            List {
                if let text = title.overview { Text(text) }
                ForEach(facts, id: \.0) { fact in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(fact.0).font(.caption).foregroundStyle(Theme.dim)
                        Text(fact.1).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle(title.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Klar") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}
