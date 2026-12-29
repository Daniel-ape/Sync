import SwiftUI

private struct CloudEntry: Identifiable { var service: Service; var item: CloudItem; var id: String { service.rawValue + item.id } }

/// Everything in all connected debrid accounts, in one list.
struct CloudView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.horizontalSizeClass) private var width
    @State private var all: [CloudEntry] = []
    @State private var filter = ""
    @State private var order = "date"
    @State private var loading = false
    @State private var problems: [String] = []
    private var side: CGFloat { width == .regular ? 28 : 16 }

    private var shown: [CloudEntry] {
        let list = all.filter { filter.isEmpty || $0.item.name.localizedCaseInsensitiveContains(filter) }
        switch order {
        case "name": return list.sorted { $0.item.name.localizedStandardCompare($1.item.name) == .orderedAscending }
        case "size": return list.sorted { ($0.item.size ?? 0) > ($1.item.size ?? 0) }
        default: return list.sorted { ($0.item.date ?? .distantPast) > ($1.item.date ?? .distantPast) }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    if app.services.isEmpty {
                        Message(icon: "cloud", heading: "No cloud connected", text: "Connect Real-Debrid, Premiumize, AllDebrid or TorBox in Settings.").padding(.top, 60)
                    } else {
                        SearchBox(text: $filter, prompt: "Search your cloud")
                        ForEach(problems, id: \.self) { Text($0).font(.footnote).foregroundStyle(Theme.accent) }
                        if loading && all.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(.top, 60) }
                        else if shown.isEmpty { Text(all.isEmpty ? "Your cloud is empty." : "No results.").foregroundStyle(Theme.dim) }
                        LazyVStack(spacing: 10) {
                            ForEach(shown) { entry in
                                NavigationLink { CloudFilesView(service: entry.service, item: entry.item) } label: { CloudRow(entry: entry, wide: width == .regular) }
                                    .buttonStyle(Press(depth: 0.98)).disabled(!entry.item.ready)
                            }
                        }
                    }
                }
                .padding(.horizontal, side).padding(.vertical, 20)
            }
            .movesDock()
            .background(Theme.ink)
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await load() }
        }
        .task(id: app.services) { all = []; await load() }
    }

    private var header: some View {
        PageHeader(name: "Cloud", detail: all.isEmpty ? "" : "\(all.count) folders and files · \(cloudSize(all.compactMap(\.item.size).reduce(0, +)))") {
            if !all.isEmpty {
                Menu {
                    Picker("Sort", selection: $order) { Text("Newest first").tag("date"); Text("Name").tag("name"); Text("Largest first").tag("size") }
                } label: { SortIcon() }
            }
        }
    }

    private func load() async {
        loading = true
        // All services at once. A slow one does not hold up the others.
        let clients = app.services.compactMap { service in app.debrid(service).map { (service, $0) } }
        var found: [CloudEntry] = [], failed: [String] = []
        await withTaskGroup(of: ([CloudEntry], String?).self) { group in
            for (service, client) in clients {
                group.addTask {
                    do { return (try await client.cloud().map { CloudEntry(service: service, item: $0) }, nil) } catch { return ([], error.localizedDescription) }
                }
            }
            for await (entries, problem) in group { found += entries; if let problem { failed.append(problem) } }
        }
        // A newer round has taken over, or the page was left. The next visit reads again.
        if Task.isCancelled { return }
        all = found
        problems = failed
        loading = false
    }
}

private struct CloudRow: View {
    let entry: CloudEntry
    let wide: Bool
    private var facts: String {
        let date = entry.item.date?.formatted(date: .abbreviated, time: .omitted)
        return [entry.item.ready ? nil : "Downloading", entry.item.size.map(cloudSize), date].compactMap { $0 }.joined(separator: " · ")
    }
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: entry.item.link == nil ? "folder.fill" : "film").font(.title2).foregroundStyle(Theme.accent).frame(width: 34)
            if wide {
                Text(entry.item.name).font(.headline).lineLimit(1)
                Spacer(minLength: 12)
                Text(facts).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.dim).lineLimit(1).fixedSize()
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.item.name).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                    Text(facts).font(.caption.monospacedDigit()).foregroundStyle(Theme.dim)
                }
                Spacer(minLength: 0)
            }
            Text(wide ? entry.service.name : entry.service.short).font(.caption.weight(.bold)).padding(.horizontal, 12).padding(.vertical, 7).background(Theme.line, in: Capsule())
        }
        .foregroundStyle(Theme.paper)
        .padding(.horizontal, 18).frame(minHeight: 64)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .opacity(entry.item.ready ? 1 : 0.6)
        .contentShape(Rectangle())
    }
}

private func cloudSize(_ bytes: Double) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary) }

private struct CloudFilesView: View {
    @EnvironmentObject private var app: AppModel
    let service: Service
    let item: CloudItem
    @State private var files: [CloudFile]?
    @State private var opening: String?
    @State private var playing: Playing?
    @State private var error: String?

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(Theme.accent).listRowBackground(Color.clear) }
            if let files {
                if files.isEmpty { Text("No video here.").foregroundStyle(Theme.dim).listRowBackground(Color.clear) }
                ForEach(files) { file in
                    Button { open(file) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "play.fill").foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(file.name).font(.subheadline).lineLimit(2)
                                if let size = file.size { Text(cloudSize(size)).font(.caption).foregroundStyle(Theme.dim) }
                            }
                            Spacer()
                            if opening == file.id { ProgressView() }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(Press(depth: 0.98)).disabled(opening != nil).listRowBackground(Theme.ink)
                }
            } else if error == nil { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
        }
        .withoutDock()
        .listStyle(.plain).scrollContentBackground(.hidden).background(Theme.ink)
        .navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task {
            guard files == nil, let client = app.debrid(service) else { return }
            do { files = try await client.files(item) } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
        .fullScreenCover(item: $playing) { p in
            let title = Title(id: "cloud:" + p.stream.url, kind: .movie, name: p.stream.name)
            PlayerScreen(stream: p.stream, native: false, target: Target(title: title), full: title, next: nil) { result in
                playing = nil
                if case .failed(let text) = result { error = text }
            }
        }
    }

    private func open(_ file: CloudFile) {
        guard let client = app.debrid(service) else { return }
        opening = file.id
        error = nil
        Task {
            do { playing = Playing(stream: try await client.stream(file, in: item), native: false) } catch { self.error = error.localizedDescription }
            opening = nil
        }
    }
}
