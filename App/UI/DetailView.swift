import SwiftUI

struct PlayRequest: Identifiable { var target: Target; var auto: Bool; var id: String { target.id + "\(auto)" } }

struct DetailView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.openURL) private var openURL
    let start: Title
    @State private var full: Title?
    @State private var play: PlayRequest?
    @State private var error: String?
    @State private var wholeText = false
    @State private var info = false
    @State private var forgetting = false
    @Environment(\.horizontalSizeClass) private var width

    private var side: CGFloat { width == .regular ? 28 : 16 }
    private var title: Title { full ?? start }
    private var target: Target? {
        if title.kind == .movie { return Target(title: title) }
        return full.flatMap { t in app.library.upNext(t).map { Target(title: t, episode: $0) } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Color.clear.frame(height: width == .regular ? 480 : 380)
                    .background { Picture(address: title.background) }
                    .clipped()
                    .overlay { LinearGradient(stops: [.init(color: Theme.ink.opacity(0.4), location: 0), .init(color: .clear, location: 0.3), .init(color: Theme.ink, location: 1)], startPoint: .top, endPoint: .bottom) }
                    .overlay(alignment: .bottomLeading) {
                        VStack(alignment: .leading, spacing: 10) {
                            TitleArt(title: title, size: width == .regular ? 52 : 38).frame(maxWidth: width == .regular ? 380 : 280, maxHeight: width == .regular ? 150 : 110, alignment: .leading)
                            FactLine(title: title)
                            if let full, full.kind == .series {
                                let count = app.library.seen(nil, of: full)
                                Text("\(full.seasons.filter { $0 > 0 }.count) säsonger · \(count.seen) av \(count.all) avsnitt sedda").font(.footnote.weight(.medium)).foregroundStyle(Theme.dim)
                            }
                        }
                        .padding(.horizontal, side)
                    }
                VStack(alignment: .leading, spacing: 20) {
                    if let text = title.overview {
                        Text(text).font(.body).foregroundStyle(Theme.paper.opacity(0.88)).lineLimit(wholeText ? nil : 4)
                            .onTapGesture { withAnimation { wholeText.toggle() } }
                    }
                    actions
                    if let error { Text(error).font(.footnote).foregroundStyle(Theme.accent) }
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, side)
                clips.padding(.horizontal, side)
            }
            .padding(.bottom, 32)
        }
        .movesDock()
        .ignoresSafeArea(edges: .top)
        .background(Theme.ink)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard full == nil else { return }
            do {
                full = try await app.fullTitle(start)
            } catch { self.error = error.localizedDescription }
        }
        .task(id: target?.id) {
            // A short pause, so that just passing by does not start a search.
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !Task.isCancelled, let target { app.prefetch(target) }
        }
        .sheet(isPresented: $info) { InfoSheet(title: title) }
        .confirmationDialog("Glömma allt du sett av \(title.name)?", isPresented: $forgetting, titleVisibility: .visible) {
            Button("Glöm position och historik", role: .destructive) { app.forget(title) }
        } message: { Text("Gäller bara den här appen. Trakt ändras inte.") }
        .fullScreenCover(item: $play) { SourcesView(target: $0.target, auto: $0.auto) }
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

    /// Everything you can do with the title, one plain row each.
    private var actions: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                Button { begin(target) } label: { rowLabel(playLabel, "play.fill") }.buttonStyle(.plain).disabled(target == nil)
                if let full, let episode = target?.episode {
                    step("backward.end.fill", "Förra avsnittet", full.episode(before: episode), full)
                    step("forward.end.fill", "Nästa avsnitt", full.episode(after: episode), full)
                    Button {
                        if let any = full.episodes.filter({ $0.season > 0 && $0.isOut }).randomElement() { begin(Target(title: full, episode: any)) }
                    } label: { Image(systemName: "shuffle").font(.headline).frame(width: 48, height: 54).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("Slumpa ett avsnitt")
                }
            }
            .foregroundStyle(Theme.paper)
            .background(Theme.accent, in: Capsule())
            Button { app.toggleList(title) } label: {
                rowLabel(app.library.isListed(title) ? "I min lista" : "Lägg i min lista", app.library.isListed(title) ? "bookmark.fill" : "bookmark")
            }
            .buttonStyle(.plain)
            if let full, full.kind == .series {
                NavigationLink { EpisodesView(full: full) } label: { rowLabel("Fler avsnitt", "rectangle.stack.fill") }.buttonStyle(.plain)
            }
            Button { info = true } label: { rowLabel("Mer information", "info.circle") }.buttonStyle(.plain)
            Menu {
                if let target {
                    Button { play = PlayRequest(target: target, auto: !app.preferences.autoPlay) } label: { Label(app.preferences.autoPlay ? "Välj källa" : "Spela bästa källan direkt", systemImage: "bolt") }
                    Button { app.setWatched(target, !app.library.isWatched(target), full: title) } label: {
                        Label((app.library.isWatched(target) ? "Markera som osedd" : "Markera som sedd") + (target.episode.map { ": \($0.code)" } ?? ""), systemImage: "checkmark.circle")
                    }
                }
                if let item = app.library.progress[title.id] { Button { app.removeFromContinue(item) } label: { Label("Ta bort från Tittar på", systemImage: "xmark.circle") } }
                Button(role: .destructive) { forgetting = true } label: { Label("Glöm historiken", systemImage: "trash") }
            } label: { rowLabel("Hantera", "slider.horizontal.3") }
        }
        .frame(maxWidth: 440)
    }

    private func begin(_ target: Target?) {
        if let target { play = PlayRequest(target: target, auto: app.preferences.autoPlay) }
    }

    private func step(_ icon: String, _ label: String, _ episode: Episode?, _ full: Title) -> some View {
        Button { if let episode { begin(Target(title: full, episode: episode)) } } label: {
            Image(systemName: icon).font(.headline).opacity(episode == nil ? 0.35 : 1).frame(width: 48, height: 54).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(episode == nil).accessibilityLabel(label)
    }

    private func rowLabel(_ text: String, _ icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold)).frame(width: 26)
            Text(text).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.paper)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, minHeight: 54)
        .contentShape(Rectangle())
    }

    private var playLabel: String {
        guard let target else { return "Laddar…" }
        let verb = app.library.resumePoint(target) == nil ? "Spela" : "Fortsätt"
        return target.episode.map { "\(verb) \($0.code)" } ?? verb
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
