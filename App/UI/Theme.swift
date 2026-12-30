import SwiftUI

enum Theme {
    /// Set by RootView before anything under it is drawn. The whole app is drawn anew when it changes.
    private(set) static var palette = Palette.all[0]
    static func use(_ id: String) { if palette.id != id { palette = Palette.named(id) } }

    static var ink: Color { Color(hex: palette.ink) }
    static var panel: Color { Color(hex: palette.panel) }
    static var raised: Color { Color(hex: palette.raised) }
    static var line: Color { Color(hex: palette.line) }
    static var dim: Color { Color(hex: palette.dim) }
    static var accent: Color { Color(hex: palette.accent) }
    static var fill: Color { Color(hex: palette.fill) }
    static var fillEnd: Color { Color(hex: palette.fillEnd) }
    static var on: Color { Color(hex: palette.on) }
    static var box: Color { Color(hex: palette.box) }
    static var control: Color { Color(hex: palette.control) }
    static let paper = Color(hex: 0xFFFFFF)
    static let gold = Color(hex: 0xFFFFFF)
    static let ready = Color(hex: 0xFFFFFF)

    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy).width(.condensed) }

    /// Colour of the quality: 4K yellow, 1080p and 720p the theme's own, cinema copies blue, the rest grey. The grey theme uses white, dark and grey.
    static func quality(_ r: Release) -> Color {
        if r.cam { return Color(hex: palette.gray ? 0x1C1C1C : 0x1F6BE0) }
        if r.height >= 2160 { return Color(hex: palette.gray ? 0xFFFFFF : 0xFFC83D) }
        return r.height >= 720 ? box : Color(hex: 0x5E5E5E)
    }
}

/// A section of settings whose rows have the theme's colour.
struct Rows<C: View, H: View, F: View>: View {
    let content: C
    let header: H
    let footer: F
    init(@ViewBuilder content: () -> C, @ViewBuilder header: () -> H, @ViewBuilder footer: () -> F) {
        self.content = content()
        self.header = header()
        self.footer = footer()
    }
    var body: some View { Section { content } header: { header } footer: { footer }.listRowBackground(Theme.panel) }
}
extension Rows where H == EmptyView, F == EmptyView {
    init(@ViewBuilder content: () -> C) { self.init(content: content, header: { EmptyView() }, footer: { EmptyView() }) }
}
extension Rows where H == EmptyView {
    init(@ViewBuilder content: () -> C, @ViewBuilder footer: () -> F) { self.init(content: content, header: { EmptyView() }, footer: footer) }
}
extension Rows where H == Text, F == EmptyView {
    init(_ name: String, @ViewBuilder content: () -> C) { self.init(content: content, header: { Text(name) }, footer: { EmptyView() }) }
}

extension Color {
    nonisolated init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// A picture that fills the whole screen. It is laid over an empty area of the screen's own size,
/// because a filling image is wider than the screen and would otherwise push everything beside it out of view.
struct Backdrop: View {
    let address: String?
    var body: some View { Color.clear.overlay { Picture(address: address, pixels: 1800) }.clipped().ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true) }
}

struct Poster: View {
    @EnvironmentObject private var app: AppModel
    let title: Title
    private var lying: Bool { app.preferences.posterStyle == "lying" }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            picture
            // A lying picture seldom says what the title is called.
            if lying { Text(title.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paper).lineLimit(1).frame(height: PosterSize.name - 6) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.name)
    }
    private var picture: some View {
        Color.clear
            .aspectRatio(lying ? 16 / 9 : 2 / 3, contentMode: .fit)
            .background {
                ZStack {
                    Theme.panel
                    if lying {
                        Image(systemName: "film").font(.title2).foregroundStyle(Theme.dim)
                        Picture(address: title.wide, pixels: 900)
                    } else {
                        Text(title.name).font(.footnote.weight(.semibold)).foregroundStyle(Theme.dim).multilineTextAlignment(.center).padding(8)
                        Picture(address: title.poster?.replacingOccurrences(of: "/poster/small/", with: "/poster/medium/"), pixels: 720)
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if title.kind == .movie && app.library.watched.contains(title.id) {
                    Image(systemName: "checkmark").font(.caption2.bold()).foregroundStyle(Theme.ink).padding(5).background(Theme.ready, in: Circle()).padding(6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).hairline(12)
            .contextMenu {
                Button { app.toggleList(title) } label: { Label(app.library.isListed(title) ? "Remove from list" : "Add to list", systemImage: "bookmark") }
                if title.kind == .movie {
                    let seen = app.library.watched.contains(title.id)
                    Button { app.setWatched(Target(title: title), !seen, full: title) } label: { Label(seen ? "Mark as unwatched" : "Mark as watched", systemImage: "checkmark.circle") }
                }
            }
    }
}

/// A whole catalog list, loaded further as you scroll.
struct ShelfView: View {
    @EnvironmentObject private var app: AppModel
    let shelf: HomeEntry
    @Environment(\.horizontalSizeClass) private var width
    @State private var titles: [Title] = []
    @State private var loading = false
    @State private var atEnd = false
    @State private var page = 1
    @State private var error: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if width == .regular { Text(shelf.name).font(Theme.display(38)).foregroundStyle(Theme.paper).pageSides() }
                PosterGrid(titles: titles) { Task { await more() } }
            }
            .padding(.top, width == .regular ? 40 : 8).padding(.bottom, 8)
            if loading { ProgressView().padding() }
            if let error { Message(icon: "wifi.slash", heading: "Could not load", text: error, button: "Try again") { Task { await more() } } }
        }
        .movesDock()
        .background(Theme.ink)
        .navigationTitle(width == .regular ? "" : shelf.name)
        .task { if titles.isEmpty { await more() } }
    }
    private func more() async {
        guard !loading, !atEnd else { return }
        loading = true
        error = nil
        do {
            let new = try await app.titles(shelf, page: page, have: titles.count)
            page += 1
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
    var shelf: HomeEntry?
    @Environment(\.horizontalSizeClass) private var width
    @EnvironmentObject private var app: AppModel
    private var size: CGFloat { PosterSize.row(app.preferences, wide: width == .regular) }
    var body: some View {
        if !titles.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(heading).font(Theme.display(22)).foregroundStyle(Theme.paper)
                    Spacer()
                    if let shelf { NavigationLink(value: shelf) { HStack(spacing: 4) { Text("Show all"); Image(systemName: "chevron.right").font(.caption.bold()) }.font(.subheadline.weight(.medium)).foregroundStyle(Theme.dim).frame(minHeight: 36).contentShape(Rectangle()) }.buttonStyle(Press()) }
                }
                .frame(minHeight: 36)
                .pageSides()
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(titles) { t in NavigationLink(value: t) { Poster(title: t).frame(width: size) }.buttonStyle(Press()).edgeSettle() }
                    }
                    .pageSides()
                }
                .frame(height: PosterSize.height(app.preferences, size))
            }
        }
    }
}

enum PosterSize {
    /// Room for the name under a lying picture.
    static let name: CGFloat = 26

    static func height(_ p: Preferences, _ width: CGFloat) -> CGFloat { p.posterStyle == "lying" ? (width * 9 / 16).rounded(.up) + name : width * 1.5 }

    static func row(_ p: Preferences, wide: Bool) -> CGFloat {
        if p.posterStyle == "lying" {
            switch p.posterSize {
            case "small": return wide ? 232 : 180
            case "large": return wide ? 336 : 264
            default: return wide ? 284 : 220
            }
        }
        switch p.posterSize {
        case "small": return wide ? 156 : 112
        case "large": return wide ? 236 : 164
        default: return wide ? 196 : 138
        }
    }
    static func grid(_ p: Preferences, wide: Bool) -> CGFloat {
        if p.posterStyle == "lying" {
            switch p.posterSize {
            case "small": return wide ? 220 : 150
            case "large": return wide ? 350 : 300
            default: return wide ? 280 : 160
            }
        }
        switch p.posterSize {
        case "small": return wide ? 150 : 104
        case "large": return wide ? 270 : 165
        default: return wide ? 205 : 150
        }
    }
}

struct PosterGrid: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.horizontalSizeClass) private var width
    let titles: [Title]
    var reachedEnd: () -> Void = {}
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: PosterSize.grid(app.preferences, wide: width == .regular)), spacing: 14)], spacing: 14) {
            ForEach(titles) { t in
                NavigationLink(value: t) { Poster(title: t) }.buttonStyle(Press())
                    .onAppear { if t.id == titles.last?.id { reachedEnd() } }
            }
        }
        .padding(.horizontal, width == .regular ? 28 : 16)
    }
}

struct Bar: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.25))
                Capsule().fill(Theme.accent).frame(width: g.size.width * value).animation(.easeOut(duration: 0.4), value: value)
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
            .foregroundStyle(filled ? Theme.on : Theme.paper)
            .liquidGlass(in: Capsule(), tint: filled ? Theme.fill : nil)
            .scaleEffect(configuration.isPressed ? 0.965 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

extension View {
    /// Apple's Liquid Glass on iOS 26 and later, a blurred surface on older versions.
    @ViewBuilder func liquidGlass<S: Shape>(in shape: S, tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            // Without a content shape only the drawn icon takes a tap, and the rest falls through.
            glassEffect(.regular.tint(tint).interactive(), in: shape).contentShape(shape)
        } else {
            background(.ultraThinMaterial, in: shape).background(tint ?? .clear, in: shape).contentShape(shape)
        }
    }
}

struct SearchBox: View {
    @Binding var text: String
    let prompt: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.dim)
            TextField(LocalizedStringKey(prompt), text: $text).autocorrectionDisabled().textInputAutocapitalization(.never).foregroundStyle(Theme.paper)
            if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.dim).frame(width: 32, height: 44) }.buttonStyle(Press()).accessibilityLabel("Clear") }
        }
        .font(.title3)
        .padding(.horizontal, 20).frame(minHeight: 56)
        .liquidGlass(in: Capsule())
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

/// Keeps the rows of a list at a comfortable width. The list itself still fills the screen, so it scrolls from anywhere.
private struct ReadableRows: ViewModifier {
    @State private var room: CGFloat = 0
    func body(content: Content) -> some View {
        inset(content)
            .frame(maxWidth: .infinity)
            .background {
                GeometryReader { g in
                    Color.clear.onAppear { room = g.size.width }.onChange(of: g.size.width) { room = $0 }
                }
            }
    }
    @ViewBuilder private func inset(_ content: Content) -> some View {
        if #available(iOS 17.0, *) {
            // nil keeps the system's own margin where the screen is narrow.
            content.contentMargins(.horizontal, room > 800 ? (room - 760) / 2 : nil, for: .scrollContent)
        } else { content }
    }
}

extension View {
    func readableRows() -> some View { modifier(ReadableRows()) }
}

/// The same margin on every page, so headings, rows and buttons line up.
private struct PageSides: ViewModifier {
    @Environment(\.horizontalSizeClass) private var width
    func body(content: Content) -> some View { content.padding(.horizontal, width == .regular ? 28 : 16) }
}
extension View {
    func pageSides() -> some View { modifier(PageSides()) }
}

/// Page title with a line under it, and room for one button to the right.
struct PageHeader<T: View>: View {
    let name: String
    var detail: String = ""
    @ViewBuilder let button: () -> T
    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                PageTitle(name: name)
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(Theme.dim) }
            }
            Spacer()
            button()
        }
    }
}

/// The round button used for sorting.
struct SortIcon: View {
    var body: some View {
        Image(systemName: "arrow.up.arrow.down").font(.headline).foregroundStyle(Theme.paper).frame(width: 48, height: 48).liquidGlass(in: Circle())
            .accessibilityLabel("Sort")
    }
}
