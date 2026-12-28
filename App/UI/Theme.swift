import SwiftUI

enum Theme {
    static let ink = Color(hex: 0x000000)
    static let panel = Color(hex: 0x161616)
    static let line = Color(hex: 0x2B2B2B)
    static let paper = Color(hex: 0xFFFFFF)
    static let dim = Color(hex: 0xA6A6A6)
    static let accent = Color(hex: 0xE3263A)
    static let gold = Color(hex: 0xFFFFFF)
    static let ready = Color(hex: 0xFFFFFF)

    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy).width(.condensed) }

    static func quality(_ height: Int) -> Color {
        switch height {
        case 2160...: return gold
        case 1080...: return Color(hex: 0xBDBDBD)
        case 720...: return dim
        default: return line
        }
    }
}

extension Color {
    nonisolated init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

struct Picture: View {
    let address: String?
    var mode: ContentMode = .fill
    var body: some View {
        AsyncImage(url: address.flatMap(Web.url), transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
            if let image = phase.image { image.resizable().aspectRatio(contentMode: mode) } else { Color.clear }
        }
    }
}

struct Poster: View {
    @EnvironmentObject private var app: AppModel
    let title: Title
    var body: some View {
        Color.clear
            .aspectRatio(2 / 3, contentMode: .fit)
            .background {
                ZStack {
                    Theme.panel
                    Text(title.name).font(.footnote.weight(.semibold)).foregroundStyle(Theme.dim).multilineTextAlignment(.center).padding(8)
                    Picture(address: title.poster)
                }
            }
            .overlay(alignment: .topTrailing) {
                if title.kind == .movie && app.library.watched.contains(title.id) {
                    Image(systemName: "checkmark").font(.caption2.bold()).foregroundStyle(Theme.ink).padding(5).background(Theme.ready, in: Circle()).padding(6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title.name)
    }
}

struct Shelf: Hashable {
    var name: String
    var kind: Kind
    var list: Catalog.List
    var genre: String?
}

/// A whole catalog list, loaded further as you scroll.
struct ShelfView: View {
    @EnvironmentObject private var app: AppModel
    let shelf: Shelf
    @State private var titles: [Title] = []
    @State private var loading = false
    @State private var atEnd = false
    @State private var error: String?
    var body: some View {
        ScrollView {
            PosterGrid(titles: titles) { Task { await more() } }.padding(.vertical, 8)
            if loading { ProgressView().padding() }
            if let error { Message(icon: "wifi.slash", heading: "Det gick inte att hämta", text: error, button: "Försök igen") { Task { await more() } } }
        }
        .background(Theme.ink)
        .navigationTitle(shelf.name)
        .task { if titles.isEmpty { await more() } }
    }
    private func more() async {
        guard !loading, !atEnd else { return }
        loading = true
        error = nil
        do {
            let new = try await app.catalog.list(shelf.kind, shelf.list, genre: shelf.genre, skip: titles.count)
            let have = Set(titles.map(\.id)), fresh = new.filter { !have.contains($0.id) }
            titles += fresh
            atEnd = fresh.isEmpty
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        loading = false
    }
}

struct PosterRow: View {
    let heading: String
    let titles: [Title]
    var shelf: Shelf?
    @Environment(\.horizontalSizeClass) private var width
    private var size: CGFloat { width == .regular ? 156 : 118 }
    var body: some View {
        if !titles.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(heading).font(Theme.display(22)).foregroundStyle(Theme.paper)
                    Spacer()
                    if let shelf { NavigationLink("Visa alla", value: shelf).font(.subheadline.weight(.medium)).frame(minHeight: 44) }
                }
                .padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(titles) { t in NavigationLink(value: t) { Poster(title: t).frame(width: size) }.buttonStyle(.plain) }
                    }
                    .padding(.horizontal, 16)
                }
                .frame(height: size * 1.5)
            }
        }
    }
}

struct PosterGrid: View {
    let titles: [Title]
    var reachedEnd: () -> Void = {}
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 10)], spacing: 10) {
            ForEach(titles) { t in
                NavigationLink(value: t) { Poster(title: t) }.buttonStyle(.plain)
                    .onAppear { if t.id == titles.last?.id { reachedEnd() } }
            }
        }
        .padding(.horizontal, 16)
    }
}

struct Bar: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.25))
                Capsule().fill(Theme.accent).frame(width: g.size.width * value)
            }
        }
        .frame(height: 3)
    }
}

struct MainButton: ButtonStyle {
    var filled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(Theme.paper)
            .background(filled ? Theme.accent : Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct Message: View {
    let icon: String
    let heading: String
    let text: String
    var button: String?
    var action: () -> Void = {}
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.largeTitle).foregroundStyle(Theme.dim)
            Text(heading).font(Theme.display(22)).foregroundStyle(Theme.paper)
            Text(text).font(.subheadline).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
            if let button { Button(button, action: action).buttonStyle(.borderedProminent).foregroundStyle(Theme.paper).padding(.top, 6) }
        }
        .padding(28)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity)
    }
}
