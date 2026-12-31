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
    @State private var restarting = false
    @State private var similar: [Title] = []
    @State private var cast: [Person] = []
    @State private var ratings: [Rating] = []
    @Environment(\.horizontalSizeClass) private var width

    private var side: CGFloat { width == .regular ? 28 : 16 }
    private var title: Title { full ?? start }
    /// A kids profile only opens titles that are known to suit it.
    private var barred: Bool { app.profile.isKids && full.map { !KidsRule.allows($0) } ?? false }
    private var target: Target? {
        if app.profile.isKids, full == nil || barred { return nil }
        if title.kind == .movie { return Target(title: title) }
        return full.flatMap { t in app.library.upNext(t).map { Target(title: t, episode: $0) } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Color.clear.frame(height: width == .regular ? 480 : 380)
                    .background { Color.clear.overlay { Picture(address: title.background, pixels: 1800).slowZoom() }
                    .overlay { LinearGradient(stops: [.init(color: Theme.ink.opacity(0.4), location: 0), .init(color: .clear, location: 0.3), .init(color: Theme.ink, location: 1)], startPoint: .top, endPoint: .bottom) }
                    .clipped().stretchy(width == .regular ? 480 : 380) }
                    .overlay(alignment: .bottomLeading) {
                        VStack(alignment: .leading, spacing: 10) {
                            TitleArt(title: title, size: width == .regular ? 52 : 38).frame(maxWidth: width == .regular ? 380 : 280, maxHeight: width == .regular ? 150 : 110, alignment: .leading)
                            FactLine(title: title, star: false)
                            if let full, full.kind == .series {
                                let count = app.library.seen(nil, of: full)
                                Text("\(full.seasons.filter { $0 > 0 }.count) seasons · " + (app.library.again?[full.id].map { "Watching again, \($0.count) of \(count.all) episodes" } ?? "\(count.seen) of \(count.all) episodes watched")).font(.footnote.weight(.medium)).foregroundStyle(Theme.dim)
                            }
                        }
                        .padding(.horizontal, side).rise()
                    }
                // Everything about the title comes first, right under its name. The buttons follow.
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 16) { scores; story; people }.frame(maxWidth: 760, alignment: .leading)
                    actions.frame(maxWidth: width == .regular ? 380 : .infinity)
                    problem
                }
                .padding(.horizontal, side).rise(1)
                if !cast.isEmpty { PeopleRow(people: cast).rise() }
                if !app.profile.isKids { clips.rise(3) }
                if !similar.isEmpty { PosterRow(heading: "More like this", titles: similar).rise() }
            }
            .padding(.bottom, 32)
        }
        .movesDock()
        .ignoresSafeArea(edges: .top)
        .background(Theme.ink)
        .overlay {
            if barred {
                Message(icon: "figure.and.child.holdinghands", heading: "Not in this profile", text: "This title is not marked as suitable for the whole family.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.ink)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await load()
        }
        .task(id: "\(full == nil) \(app.hasTMDB)") {
            guard let full, cast.isEmpty else { return }
            let found = await app.people(full)
            if !Task.isCancelled, !found.isEmpty { withAnimation(.easeOut(duration: 0.25)) { cast = found } }
        }
        .task(id: "\(full == nil) \(app.hasMDBList) \(app.imdbRound)") {
            guard let full else { return }
            let new = await app.ratings(full)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.25)) { ratings = new } }
        }
        .task(id: target?.id) {
            // A short pause, so that just passing by does not start a search.
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !Task.isCancelled, let target { app.prefetch(target) }
        }
        .sheet(isPresented: $info) { InfoSheet(title: title) }
        .confirmationDialog("Forget everything you've watched of \(title.name)?", isPresented: $forgetting, titleVisibility: .visible) {
            Button("Forget position and history", role: .destructive) { app.forget(title) }
        } message: { Text("Only affects this app. Trakt is not changed.") }
        .confirmationDialog("Watch \(title.name) again from the first episode?", isPresented: $restarting, titleVisibility: .visible) {
            Button("Start from the first episode") { if let full { begin(app.watchAgain(full)) } }
        } message: { Text("Everything you've watched stays marked. Only the place where you continue moves.") }
        .fullScreenCover(item: $play) { SourcesView(target: $0.target, auto: $0.auto) }
    }

    /// Runs again when the page comes back, in case it was left before everything had arrived.
    private func load() async {
        if full == nil {
            error = nil
            do { full = try await app.fullTitle(start) } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
        if similar.isEmpty, !Task.isCancelled { similar = await app.similar(title) }
    }

    @ViewBuilder private var problem: some View {
        if let error {
            HStack(spacing: 12) {
                Text(error).font(.footnote).foregroundStyle(Theme.accent)
                Button("Try again") { Task { await load() } }.font(.footnote.weight(.semibold)).frame(minHeight: 44)
            }
        }
    }
    /// IMDb is there from the start, the other sites join when they have answered.
    @ViewBuilder private var scores: some View {
        let shown = ratings.isEmpty ? [Rating("imdb", title.rating.flatMap(Double.init))].compactMap { $0 } : ratings
        if !shown.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(shown) { r in
                        if r.source == "IMDb", !app.profile.isKids, let page = URL(string: "https://www.imdb.com/title/\(title.id)/") {
                            Link(destination: page) { score(r, star: true) }.accessibilityHint("Opens IMDb")
                        } else { score(r, star: r.source == "IMDb") }
                    }
                }
            }
        }
    }
    private func score(_ r: Rating, star: Bool) -> some View {
        HStack(spacing: 10) {
            if star { Image(systemName: "star.fill").font(.title3).foregroundStyle(Theme.accent) }
            VStack(alignment: .leading, spacing: 2) {
                Text(r.value).font((star ? Font.title3 : .headline).monospacedDigit().weight(.bold)).foregroundStyle(Theme.paper)
                Text(r.source + (r.votes.map { " · \($0) votes" } ?? "")).font(.caption).foregroundStyle(Theme.dim).fixedSize()
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9).frame(minHeight: 58)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).hairline(12)
        .accessibilityElement(children: .combine)
    }
    @ViewBuilder private var story: some View {
        if let text = title.overview {
            Text(text).font(.body).foregroundStyle(Theme.paper.opacity(0.88)).lineLimit(wholeText ? nil : 5)
                .onTapGesture { withAnimation { wholeText.toggle() } }
        }
    }
    @ViewBuilder private var people: some View {
        VStack(alignment: .leading, spacing: 8) {
            credit("Director", title.directors.prefix(3))
            // With pictures there is a row of its own further down.
            if cast.isEmpty { credit("Cast", title.cast.prefix(5)) }
        }
    }
    @ViewBuilder private func credit(_ name: String, _ who: ArraySlice<String>) -> some View {
        if !who.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(name).foregroundStyle(Theme.dim).frame(width: 64, alignment: .leading)
                Text(who.joined(separator: ", ")).foregroundStyle(Theme.paper)
            }
            .font(.subheadline)
        }
    }

    @ViewBuilder private var clips: some View {
        if !title.trailers.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Trailers and clips").font(Theme.display(22)).foregroundStyle(Theme.paper).padding(.horizontal, side)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Array(title.trailers.prefix(8).enumerated()), id: \.element) { number, id in
                            Button { if let url = URL(string: "https://www.youtube.com/watch?v=" + id) { openURL(url) } } label: {
                                Color.clear.frame(width: 224, height: 126)
                                    .background { ZStack { Theme.panel; Picture(address: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg") } }
                                    .overlay { Image(systemName: "play.fill").font(.title2).foregroundStyle(.white).shadow(radius: 6) }
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).hairline(12)
                            }
                            .buttonStyle(Press()).accessibilityLabel("Clip \(number + 1), opens on YouTube")
                        }
                    }
                    .padding(.horizontal, side)
                }
            }
        }
    }

    /// Everything you can do with the title, one plain row each.
    private var actions: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                Button { begin(target) } label: { rowLabel(playLabel, "play.fill", Theme.on) }.buttonStyle(Press()).disabled(target == nil)
                if let full, let episode = target?.episode {
                    step("backward.end.fill", "Previous episode", full.episode(before: episode), full)
                    step("forward.end.fill", "Next episode", full.episode(after: episode), full)
                    Button {
                        if let any = full.episodes.filter({ $0.season > 0 && $0.isOut }).randomElement() { begin(Target(title: full, episode: any)) }
                    } label: { Image(systemName: "shuffle").font(.headline).frame(width: 48, height: 54).contentShape(Rectangle()) }
                        .buttonStyle(Press()).accessibilityLabel("Random episode")
                }
            }
            .foregroundStyle(Theme.on)
            .background(LinearGradient(colors: [Theme.fill, Theme.fillEnd], startPoint: .top, endPoint: .bottom), in: Capsule())
            .overlay { Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1).allowsHitTesting(false) }
            .padding(.bottom, 6)
            if let target, app.library.resumePoint(target) != nil {
                Button { app.rewind(target); begin(target) } label: { rowLabel(target.episode.map { "Play \($0.code) from the beginning" } ?? "Play from the beginning", "arrow.counterclockwise") }.buttonStyle(Press())
            }
            if let full, full.kind == .series, app.library.seen(nil, of: full).seen > 0 {
                Button { restarting = true } label: { rowLabel("Watch series again", "repeat") }.buttonStyle(Press())
            }
            Button { Haptic.tap(); withAnimation(.easeOut(duration: 0.2)) { app.toggleList(title) } } label: {
                rowLabel(app.library.isListed(title) ? "In my list" : "Add to my list", app.library.isListed(title) ? "bookmark.fill" : "bookmark")
            }
            .buttonStyle(Press())
            if let full, full.kind == .series {
                NavigationLink { EpisodesView(full: full) } label: { rowLabel("More episodes", "rectangle.stack.fill") }.buttonStyle(Press())
            }
            Button { info = true } label: { rowLabel("More information", "info.circle") }.buttonStyle(Press())
            Menu {
                if let target {
                    Button { play = PlayRequest(target: target, auto: !app.preferences.autoPlay) } label: { Label(app.preferences.autoPlay ? "Choose source" : "Play best source now", systemImage: "bolt") }
                    Button { app.setWatched(target, !app.library.isWatched(target), full: title) } label: {
                        Label((app.library.isWatched(target) ? "Mark as unwatched" : "Mark as watched") + (target.episode.map { ": \($0.code)" } ?? ""), systemImage: "checkmark.circle")
                    }
                }
                if let item = app.library.progress[title.id] { Button { app.removeFromContinue(item) } label: { Label("Remove from Watching", systemImage: "xmark.circle") } }
                Button(role: .destructive) { forgetting = true } label: { Label("Forget history", systemImage: "trash") }
            } label: { rowLabel("Manage", "slider.horizontal.3") }
        }
        .frame(maxWidth: 480)
    }

    private func begin(_ target: Target?) {
        if let target { play = PlayRequest(target: target, auto: app.preferences.autoPlay) }
    }

    private func step(_ icon: String, _ label: String, _ episode: Episode?, _ full: Title) -> some View {
        Button { if let episode { begin(Target(title: full, episode: episode)) } } label: {
            Image(systemName: icon).font(.headline).opacity(episode == nil ? 0.35 : 1).frame(width: 48, height: 54).contentShape(Rectangle())
        }
        .buttonStyle(Press()).disabled(episode == nil).accessibilityLabel(label)
    }

    private func rowLabel(_ text: String, _ icon: String, _ color: Color = Theme.paper) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold)).swapSymbol().frame(width: 26)
            Text(text).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, minHeight: 54)
        .contentShape(Rectangle())
    }

    private var playLabel: String {
        guard let target else { return error == nil ? (full == nil ? "Loading…" : "No episodes yet") : "Play" }
        let verb = app.library.resumePoint(target) == nil ? "Play" : "Resume"
        return target.episode.map { "\(verb) \($0.code)" } ?? verb
    }
}

private struct InfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: Title
    private var facts: [(String, String)] {
        [("Released", title.released?.formatted(date: .long, time: .omitted) ?? title.year), ("Runtime", title.runtime), ("IMDb rating", title.rating),
         ("Genre", list(title.genres.map { $0 })), ("Director", list(title.directors)), ("Writer", list(title.writers)),
         ("Cast", list(title.cast)), ("Country", title.country), ("Awards", title.awards)].compactMap { name, value in value.map { (name, $0) } }
    }
    private func list(_ names: [String]) -> String? { names.isEmpty ? nil : names.joined(separator: ", ") }
    var body: some View {
        NavigationStack {
            List {
                if let text = title.overview { Text(text).listRowBackground(Theme.panel) }
                ForEach(facts, id: \.0) { fact in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(fact.0).font(.caption).foregroundStyle(Theme.dim)
                        Text(fact.1).textSelection(.enabled)
                    }
                    .listRowBackground(Theme.panel)
                }
            }
            .scrollContentBackground(.hidden).background(Theme.ink)
            .navigationTitle(title.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}
