import SwiftUI

/// All episodes of a series. Seasons stand beside the list on iPad and above it on iPhone.
struct EpisodesView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.horizontalSizeClass) private var width
    let full: Title
    @State private var season: Int?
    @State private var play: PlayRequest?

    private var current: Int { season ?? app.library.upNext(full)?.season ?? full.seasons.first ?? 1 }

    var body: some View {
        Group {
            if full.seasons.isEmpty {
                Message(icon: "rectangle.stack", heading: "No episodes yet", text: "The catalog has no episodes for this series.")
            } else if width == .regular {
                HStack(alignment: .top, spacing: 32) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            TitleArt(title: full, size: 32).frame(maxWidth: 250, maxHeight: 110, alignment: .leading).padding(.bottom, 10)
                            ForEach(full.seasons, id: \.self) { pill($0).frame(maxWidth: .infinity) }
                        }
                        .padding(.top, 64).padding(.bottom, 24)
                    }
                    .frame(width: 270)
                    ScrollView { list.padding(.top, 64).padding(.bottom, 32) }.movesDock()
                }
                .padding(.horizontal, 28)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) { ForEach(full.seasons, id: \.self) { pill($0) } }.padding(.horizontal, 16)
                        }
                        list.padding(.horizontal, 16)
                    }
                    .padding(.vertical, 12)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ink)
        .navigationTitle(width == .regular ? "" : full.name)
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $play) { SourcesView(target: $0.target, auto: $0.auto) }
    }

    private func pill(_ n: Int) -> some View {
        let count = app.library.seen(n, of: full)
        return Button { withAnimation(.easeOut(duration: 0.2)) { season = n } } label: {
            HStack(spacing: 12) {
                Text(n == 0 ? "Specials" : "Season \(n)").font(.headline)
                if width == .regular { Spacer(minLength: 0) }
                Text("\(count.seen)/\(count.all)").font(.subheadline.monospacedDigit()).opacity(0.75)
            }
            .foregroundStyle(n == current ? Theme.on : Theme.paper)
            .padding(.horizontal, 18).frame(minHeight: 48)
            .liquidGlass(in: Capsule(), tint: n == current ? Theme.fill : nil)
        }
        .buttonStyle(Press(depth: 0.98)).accessibilityAddTraits(n == current ? .isSelected : [])
    }

    private var list: some View {
        let seen = app.library.isSeasonWatched(current, of: full)
        return LazyVStack(alignment: .leading, spacing: width == .regular ? 24 : 18) {
            Button { app.setSeason(current, of: full, watched: !seen) } label: {
                Label(seen ? "Whole season watched" : "Mark season as watched", systemImage: seen ? "checkmark.circle.fill" : "checkmark.circle")
                    .font(.subheadline.weight(.medium)).foregroundStyle(seen ? Theme.accent : Theme.dim).frame(minHeight: 44)
            }
            .buttonStyle(Press(depth: 0.98))
            ForEach(full.episodes(in: current)) { row(Target(title: full, episode: $0), $0) }
        }
    }

    private func row(_ target: Target, _ e: Episode) -> some View {
        let seen = app.library.isWatched(target)
        let progress = app.library.progress[full.id].flatMap { $0.target.id == target.id ? $0.fraction : nil } ?? 0
        let wide = width == .regular
        return Button { play = PlayRequest(target: target, auto: app.preferences.autoPlay) } label: {
            HStack(alignment: wide ? .center : .top, spacing: wide ? 22 : 12) {
                Color.clear.frame(width: wide ? 288 : 146, height: wide ? 162 : 82)
                    .background { ZStack { Theme.panel; Picture(address: e.thumbnail) } }
                    .overlay(alignment: .bottom) { if progress > 0 { Bar(value: progress).padding(8) } }
                    .overlay(alignment: .topTrailing) { if seen { Image(systemName: "checkmark.circle.fill").font(wide ? .title2 : .body).foregroundStyle(Theme.ready).padding(7) } }
                    .clipShape(RoundedRectangle(cornerRadius: wide ? 16 : 10, style: .continuous))
                VStack(alignment: .leading, spacing: wide ? 7 : 4) {
                    Text(e.name).font(wide ? .title2.weight(.bold) : .subheadline.weight(.semibold)).foregroundStyle(Theme.paper).lineLimit(2)
                    Text(facts(e)).font(wide ? .subheadline : .caption).foregroundStyle(e.isOut ? Theme.dim : Theme.accent)
                    if let text = e.overview { Text(text).font(wide ? .body : .caption).foregroundStyle(Theme.paper.opacity(0.75)).lineLimit(3) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .opacity(e.isOut ? 1 : 0.6)
            .contentShape(Rectangle())
        }
        .buttonStyle(Press(depth: 0.98))
        .contextMenu {
            Button { play = PlayRequest(target: target, auto: !app.preferences.autoPlay) } label: { Label(app.preferences.autoPlay ? "Choose source" : "Play best source now", systemImage: "bolt") }
            if progress > 0 { Button { app.rewind(target); play = PlayRequest(target: target, auto: app.preferences.autoPlay) } label: { Label("Play from the beginning", systemImage: "arrow.counterclockwise") } }
            Button { app.setWatched(target, !seen, full: full) } label: { Label(seen ? "Mark as unwatched" : "Mark as watched", systemImage: "checkmark.circle") }
        }
    }

    private func facts(_ e: Episode) -> String {
        let date = e.aired?.formatted(date: .abbreviated, time: .omitted)
        return [e.code, date.map { e.isOut ? $0 : "Airs \($0)" }, full.runtime].compactMap { $0 }.joined(separator: " · ")
    }
}
