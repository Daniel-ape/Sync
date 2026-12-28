import SwiftUI

struct CloudView: View {
    @EnvironmentObject private var app: AppModel
    @State private var service: Service?
    @State private var items: [CloudItem] = []
    @State private var filter = ""
    @State private var loading = false
    @State private var error: String?
    private var current: Service? { service.flatMap { app.services.contains($0) ? $0 : nil } ?? app.services.first }

    var body: some View {
        NavigationStack {
            List {
                if app.services.isEmpty {
                    Message(icon: "cloud", heading: "Inget moln anslutet", text: "Anslut Real-Debrid, Premiumize, AllDebrid eller TorBox under Inställningar.").listRowBackground(Color.clear)
                } else {
                    if app.services.count > 1 {
                        Picker("Tjänst", selection: Binding(get: { current }, set: { service = $0 })) { ForEach(app.services) { Text($0.short).tag(Service?.some($0)) } }
                            .pickerStyle(.segmented).listRowBackground(Color.clear)
                    }
                    if let error { Text(error).foregroundStyle(Theme.accent).listRowBackground(Color.clear) }
                    if loading && items.isEmpty { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
                    else if items.isEmpty && error == nil { Text("Molnet är tomt.").foregroundStyle(Theme.dim).listRowBackground(Color.clear) }
                    ForEach(items.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }) { item in
                        if let current {
                            NavigationLink { CloudFilesView(service: current, item: item) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.name).font(.subheadline).lineLimit(2)
                                    Text([item.size.map(cloudSize), item.ready ? nil : "Laddas ner"].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(item.ready ? Theme.dim : Theme.gold)
                                }
                            }
                            .disabled(!item.ready)
                            .listRowBackground(Theme.ink)
                        }
                    }
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden).background(Theme.ink)
            .navigationTitle("Moln")
            .searchable(text: $filter, prompt: "Sök i molnet")
            .refreshable { await load() }
        }
        .task(id: current) { items = []; await load() }
    }

    private func load() async {
        guard let asked = current, let client = app.debrid(asked) else { return }
        loading = true
        error = nil
        do { let new = try await client.cloud(); if asked == current { items = new } }
        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        loading = false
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
                if files.isEmpty { Text("Ingen video här.").foregroundStyle(Theme.dim).listRowBackground(Color.clear) }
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
                    .buttonStyle(.plain).disabled(opening != nil).listRowBackground(Theme.ink)
                }
            } else if error == nil { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(Theme.ink)
        .navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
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
