import SwiftUI

/// Finds sources for one film or episode, plays the best one or lets the person choose.
struct SourcesView: View {
    @EnvironmentObject private var app: AppModel
    @State var target: Target
    @State var auto: Bool
    var body: some View {
        // A new episode starts over with a fresh search.
        SourceList(target: target, auto: $auto, finder: app.finder(for: target)) { next in
            auto = true
            target = next
        }
        .id(target.id)
    }
}

struct Playing: Identifiable {
    var stream: Stream
    var native: Bool
    var id: String { stream.url }
}

private struct SourceList: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @StateObject private var finder: SourceFinder
    let target: Target
    @Binding var auto: Bool
    let playNext: (Target) -> Void

    init(target: Target, auto: Binding<Bool>, finder: SourceFinder, playNext: @escaping (Target) -> Void) {
        self.target = target
        _auto = auto
        _finder = StateObject(wrappedValue: finder)
        self.playNext = playNext
    }

    @State private var full: Title?
    @State private var showAll = false
    @State private var opening: String?
    @State private var step = "Looking for sources"
    @State private var error: String?
    @State private var playing: Playing?
    @State private var work: Task<Void, Never>?
    /// Sources that failed on this page, so that automatic play moves on to the next one.
    @State private var failed: Set<String> = []
    @State private var last: Source?

    private var shown: [Source] {
        showAll ? finder.all.sorted { ($0.size ?? 0) > ($1.size ?? 0) } : Ranking.order(finder.all, app.preferences)
    }
    private var next: Target? {
        guard let full, let e = target.episode, let n = full.episode(after: e) else { return nil }
        return Target(title: full, episode: n)
    }

    private var previous: Target? {
        guard let full, let e = target.episode, let p = full.episode(before: e) else { return nil }
        return Target(title: full, episode: p)
    }

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()
            if auto { autoScreen } else { listScreen }
        }
        .task {
            full = target.title.episodes.isEmpty && target.title.kind == .series ? try? await app.fullTitle(target.title) : target.title
            async let search: Void = finder.search(target, app)
            if auto { await playBest() }
            await search
        }
        .onDisappear { if playing == nil { work?.cancel() } }
        .fullScreenCover(item: $playing) { item in
            PlayerScreen(stream: item.stream, native: item.native, target: target, full: full ?? target.title, next: next, previous: previous) { result in
                playing = nil
                switch result {
                case .closed: if auto { dismiss() }
                case .next: if let next { playNext(next) }
                case .previous: if let previous { playNext(previous) }
                case .failed(let text):
                    if let last { failed.insert(last.id) }
                    if auto, failed.count < 5 {
                        work = Task { await playBest() }
                    } else {
                        auto = false
                        error = text
                    }
                }
            }
        }
    }

    // MARK: Automatic

    private var autoScreen: some View {
        ZStack {
            Backdrop(address: target.title.background).opacity(0.35)
            VStack(spacing: 18) {
                Spacer()
                TitleArt(title: target.title, size: 36).frame(maxWidth: 280, maxHeight: 120)
                if target.episode != nil { Text(target.label).font(.headline).foregroundStyle(Theme.paper).multilineTextAlignment(.center) }
                ProgressView().padding(.top, 8)
                Text(step).font(.subheadline).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
                Text("\(finder.all.count) found").font(.footnote.monospacedDigit()).foregroundStyle(Theme.dim)
                Spacer()
                Button("Choose source yourself") { auto = false }.buttonStyle(MainButton(filled: false))
                Button("Cancel") { dismiss() }.frame(minHeight: 44).foregroundStyle(Theme.dim)
            }
            .padding(24)
            .frame(maxWidth: 480)
        }
    }

    private func playBest() async {
        let started = Date()
        // Wait until something good is ready, or the search is over.
        while Date().timeIntervalSince(started) < 25 {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if Task.isCancelled || !auto { return }
            if !finder.running && Date().timeIntervalSince(started) > 0.8 { break }
            let good = Ranking.order(finder.all, app.preferences).first.map { ($0.kind != "magnet" || !$0.cachedOn.isEmpty) && $0.release.height >= min(1080, app.preferences.maxHeight) } ?? false
            if good && Date().timeIntervalSince(started) > 4 { break }
        }
        var problem = "No sources found. Add more under Settings, or search again later."
        for source in Ranking.order(finder.all, app.preferences).filter({ !failed.contains($0.id) }).prefix(6) {
            if Task.isCancelled || !auto { return }
            step = "Trying \(source.release.label) from \(source.provider)"
            do {
                let stream = try await app.open(source, target)
                if Task.isCancelled || !auto { return }
                last = source
                start(stream, native: false)
                return
            } catch { failed.insert(source.id); problem = error.localizedDescription }
        }
        guard !Task.isCancelled else { return }
        auto = false
        error = problem
    }

    // MARK: Choosing

    private var listScreen: some View {
        // Sorting hundreds of sources takes a moment, so it is done once per redraw.
        let shown = self.shown
        return NavigationStack {
            List {
                header.listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                Section {
                    if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(Theme.accent) }
                }
                .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))

                Section {
                    // New answers slide into their place in the list.
                    ForEach(shown) { source in
                        Button { open(source, native: false) } label: { SourceRow(source: source, minutes: full?.minutes ?? target.title.minutes, busy: opening == source.id) }
                            .buttonStyle(Press(depth: 0.98))
                            .contextMenu { menu(source) }
                    }
                }
                .listRowBackground(Theme.ink).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 3, leading: 16, bottom: 3, trailing: 16))

                Section {
                    if !finder.running && shown.isEmpty { nothing }
                    let hidden = finder.all.count - Ranking.visible(finder.all, app.preferences).count
                    if hidden > 0 || showAll { Button(showAll ? "Use my filters" : "Show \(hidden) hidden") { showAll.toggle() } }
                }
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
                if !finder.answers.isEmpty {
                    Section("Answers from your sources") {
                        ForEach(finder.answers) { a in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(a.name).font(.subheadline)
                                    if let error = a.error { Text(error).font(.caption).foregroundStyle(Theme.accent) }
                                }
                                Spacer()
                                Text("\(a.count)").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.dim)
                            }
                        }
                        Button("Search again") { Task { await finder.again(target, app) } }.disabled(finder.running)
                    }
                    .listRowBackground(Theme.ink).listRowSeparatorTint(Theme.line)
                }
            }
            .listStyle(.plain)
            .animation(.easeOut(duration: 0.3), value: shown.map(\.id))
            .scrollContentBackground(.hidden)
            .background(Theme.ink)
            .ignoresSafeArea(edges: .top)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button { work?.cancel(); dismiss() } label: { Image(systemName: "xmark").foregroundStyle(Theme.paper) }.accessibilityLabel("Close") } }
        }
    }

    @ViewBuilder private var nothing: some View {
        let on = app.packages.packages.filter(\.enabled).count + app.addons.filter { $0.enabled && $0.streams }.count
        if on == 0 {
            Message(icon: "shippingbox", heading: "No sources added", text: "Add an addon or a package in Settings. TorBox plays the files but does not find them.")
        } else if finder.all.isEmpty {
            Message(icon: "tray", heading: "No sources", text: "Below you can see what each source answered.")
        } else {
            Message(icon: "line.3.horizontal.decrease.circle", heading: "Everything is hidden", text: "Your filters hide all \(finder.all.count) results.")
        }
    }

    private var header: some View {
        Color.clear.frame(height: 300)
            .background { Picture(address: full?.background ?? target.title.background, pixels: 1800) }
            .clipped()
            .overlay { LinearGradient(stops: [.init(color: Theme.ink.opacity(0.55), location: 0), .init(color: Theme.ink.opacity(0.15), location: 0.35), .init(color: Theme.ink, location: 1)], startPoint: .top, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 8) {
                    TitleArt(title: full ?? target.title, size: 34).frame(maxWidth: 300, maxHeight: 96, alignment: .leading)
                    if target.episode != nil { Text(target.label).font(.headline).foregroundStyle(Theme.paper) }
                    HStack(spacing: 8) {
                        if finder.running { ProgressView().controlSize(.small) }
                        Text(finder.running ? "\(finder.all.count) sources found, still searching" : "\(finder.all.count) sources found").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.dim)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 8)
            }
    }

    @ViewBuilder private func menu(_ source: Source) -> some View {
        Text(source.name)
        Button { open(source, native: false) } label: { Label("Play", systemImage: "play") }
        Button { open(source, native: true) } label: { Label("Play with AirPlay (MP4)", systemImage: "airplayvideo") }
        ForEach(ExternalPlayer.allCases) { p in
            Button { open(source, native: false, external: p) } label: { Label("Open in \(p.name)", systemImage: "arrow.up.forward.app") }
        }
        if source.kind == "magnet" {
            ForEach(app.services) { s in
                Button { cloud(source, s) } label: { Label("Add to \(s.name)", systemImage: "icloud.and.arrow.down") }
            }
        }
        Button { UIPasteboard.general.string = source.url } label: { Label("Copy link", systemImage: "doc.on.doc") }
    }

    private func open(_ source: Source, native: Bool, external: ExternalPlayer? = nil) {
        work?.cancel()
        opening = source.id
        error = nil
        work = Task {
            do {
                let stream = try await app.open(source, target)
                guard !Task.isCancelled else { return }
                opening = nil
                last = source
                start(stream, native: native, external: external)
            } catch {
                guard !Task.isCancelled else { return }
                opening = nil
                self.error = error.localizedDescription
            }
        }
    }

    private func start(_ stream: Stream, native: Bool, external: ExternalPlayer? = nil) {
        guard let player = external ?? (native ? nil : ExternalPlayer(rawValue: app.preferences.externalPlayer)) else {
            playing = Playing(stream: stream, native: native)
            return
        }
        auto = false
        if let url = player.link(stream.url) {
            openURL(url) { ok in if !ok { error = "\(player.name) does not seem to be installed." } }
        }
    }

    private func cloud(_ source: Source, _ service: Service) {
        guard let client = app.debrid(service) else { return }
        Task {
            do {
                try await client.addToCloud(source)
                app.notice = "Added to \(service.name). Try playing it when it is ready."
            } catch { self.error = error.localizedDescription }
        }
    }
}

enum ExternalPlayer: String, CaseIterable, Identifiable {
    case infuse, vlc, outplayer
    var id: String { rawValue }
    var name: String { ["infuse": "Infuse", "vlc": "VLC", "outplayer": "Outplayer"][rawValue]! }
    func link(_ address: String) -> URL? {
        switch self {
        case .infuse: return URL(string: "infuse://x-callback-url/play?url=" + HTTP.encode(address))
        case .vlc: return URL(string: "vlc-x-callback://x-callback-url/stream?url=" + HTTP.encode(address))
        case .outplayer: return URL(string: "outplayer://" + address)
        }
    }
}

struct SourceRow: View {
    let source: Source
    var minutes: Int?
    var busy = false
    @Environment(\.horizontalSizeClass) private var width
    /// Quality in its colour to the left, the file in the middle, where it comes from in red to the right.
    var body: some View {
        let r = source.release, wide = width == .regular
        HStack(spacing: 0) {
            VStack(spacing: 1) {
                Text(r.label).font(Theme.display(wide ? 21 : 17)).lineLimit(1).minimumScaleFactor(0.7)
                if source.kind != "magnet" || !source.cachedOn.isEmpty {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.fill")
                        if !source.cachedOn.isEmpty { Text(source.cachedOn.map(\.short).joined(separator: " ")) }
                    }
                    .font(.caption2.bold()).accessibilityElement(children: .ignore).accessibilityLabel("Ready to play")
                }
            }
            .foregroundStyle(r.height >= 2160 && !r.cam ? Theme.ink : Theme.paper)
            .padding(.horizontal, 6)
            .frame(width: wide ? 120 : 66).frame(maxHeight: .infinity)
            .background(Theme.quality(r))
            // Size and speed first, then picture and sound, then languages and who made it, and the file name last.
            VStack(alignment: .leading, spacing: 3) {
                if !facts.isEmpty { Text(facts).font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(Theme.paper).lineLimit(1).minimumScaleFactor(0.75) }
                let picture = r.tags + r.more
                if !picture.isEmpty { Text(picture.joined(separator: " · ")).font(.caption.weight(.medium)).foregroundStyle(Theme.paper.opacity(0.85)).lineLimit(2) }
                if !origin.isEmpty { Text(origin).font(.caption).foregroundStyle(Theme.paper.opacity(0.7)).lineLimit(1) }
                Text(source.readableName).font(facts.isEmpty && picture.isEmpty ? .subheadline : .caption).foregroundStyle(Theme.dim).lineLimit(2)
            }
            .padding(.horizontal, wide ? 16 : 10).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            ZStack {
                if busy { ProgressView().tint(Theme.paper) }
                else { Text(source.provider).font(wide ? .headline : .caption.weight(.bold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7) }
            }
            .foregroundStyle(Theme.paper)
            .padding(.horizontal, 8)
            .frame(width: wide ? 180 : 80).frame(maxHeight: .infinity)
            .background(Theme.accent)
        }
        .frame(minHeight: 50)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .contentShape(Rectangle())
    }
    private var facts: String {
        var parts: [String] = []
        if let size = source.size { parts.append(size < 1_073_741_824 ? "\(Int(size / 1_048_576)) MB" : String(format: "%.1f GB", size / 1_073_741_824)) }
        if let rate = source.bitrate(minutes: minutes) { parts.append(String(format: "%.1f Mbit/s", rate)) }
        if source.kind == "magnet" {
            if let n = source.seeders { parts.append("\(n) seeders") }
            if source.cachedOn.isEmpty { parts.append("Not cached") }
        }
        return parts.joined(separator: "  ·  ")
    }
    private var origin: String {
        let spoken = Release.languages(source.info ?? source.name)
        return [spoken.isEmpty ? nil : spoken.prefix(4).joined(separator: ", ") + (spoken.count > 4 ? " +\(spoken.count - 4)" : ""),
                source.release.group.map { "by " + $0 }, source.fileType, source.kind == "direct" ? source.host : nil].compactMap { $0 }.joined(separator: " · ")
    }
}
