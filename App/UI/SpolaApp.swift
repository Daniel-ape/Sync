import SwiftUI

@main
struct SpolaApp: App {
    @StateObject private var app = AppModel()

    init() {
        URLCache.shared = URLCache(memoryCapacity: 40_000_000, diskCapacity: 400_000_000)
        let bar = UINavigationBarAppearance()
        bar.configureWithTransparentBackground()
        bar.backgroundEffect = UIBlurEffect(style: .systemChromeMaterialDark)
        UINavigationBar.appearance().standardAppearance = bar
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(app.packages)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @State private var tab = Page.home
    @Environment(\.horizontalSizeClass) private var width
    @State private var choosing: Bool?
    /// Set by the build script to open a certain screen for a picture.
    private let demo = UserDefaults.standard.string(forKey: "demo")

    var body: some View {
        Group {
            if let demo { DemoView(screen: demo) } else if choosing ?? (app.profiles.count > 1) { ProfileScreen { choosing = false } }
            else { tabs.id(app.profile.id).onAppear { tab = Page(rawValue: app.preferences.startPage) ?? .home } }
        }
        .alert(app.notice ?? "", isPresented: Binding(get: { app.notice != nil }, set: { if !$0 { app.notice = nil } })) { Button("OK") {} }
    }

    @ViewBuilder private var tabs: some View {
        if width == .regular {
            // Home runs under the dock. The others have titles and search fields, which must stay clear of it.
            if tab == .home {
                page(tab).overlay(alignment: .top) { Dock(tab: $tab) { choosing = true } }
            } else {
                VStack(spacing: 0) {
                    Dock(tab: $tab) { choosing = true }
                    page(tab)
                }
                .background(Theme.ink)
            }
        } else {
            TabView(selection: Binding(get: { tab == .watching ? .home : tab }, set: { tab = $0 })) {
                ForEach(Page.allCases.filter { $0 != .watching }) { p in page(p).tabItem { Label(p.name, systemImage: p.icon) }.tag(p) }
            }
        }
    }

    @ViewBuilder private func page(_ p: Page) -> some View {
        switch p {
        case .home: HomeView(openSettings: { tab = .settings }, switchProfile: { choosing = true })
        case .watching: WatchingView()
        case .explore: ExploreView()
        case .list: ListView()
        case .cloud: CloudView()
        case .settings: SettingsView()
        }
    }
}

enum Page: String, CaseIterable, Identifiable {
    case home, watching, explore, list, cloud, settings
    var id: String { rawValue }
    var name: String { ["home": "Hem", "watching": "Tittar på", "explore": "Utforska", "list": "Min lista", "cloud": "Moln", "settings": "Inställningar"][rawValue]! }
    var icon: String { ["home": "play.rectangle.fill", "watching": "play.fill", "explore": "magnifyingglass", "list": "bookmark.fill", "cloud": "cloud.fill", "settings": "gearshape.fill"][rawValue]! }
}

/// The iPad's menu: a floating dock at the top. Pages scroll underneath it.
/// In narrow windows only the chosen page shows its name.
private struct Dock: View {
    @EnvironmentObject private var app: AppModel
    @Binding var tab: Page
    let switchProfile: () -> Void
    var body: some View {
        ViewThatFits(in: .horizontal) {
            items(allNames: true)
            items(allNames: false)
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(Color.white.opacity(0.15)) }
        .shadow(color: .black.opacity(0.6), radius: 18, y: 10)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(maxWidth: .infinity)
    }
    private func items(allNames: Bool) -> some View {
        HStack(spacing: 2) {
            Button(action: switchProfile) { ProfileMark(profile: app.profile, size: 38).clipShape(Circle()).frame(width: 48, height: 48) }
                .buttonStyle(.plain).accessibilityLabel("Byt profil, \(app.profile.name)")
            ForEach(Page.allCases) { p in
                Button { withAnimation(.easeOut(duration: 0.2)) { tab = p } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: p.icon).font(.system(size: 17, weight: .semibold))
                        if allNames || tab == p { Text(p.name).font(.subheadline.weight(.medium)).fixedSize() }
                    }
                    .padding(.horizontal, 15).frame(minHeight: 48)
                    .foregroundStyle(tab == p ? Theme.paper : Theme.paper.opacity(0.75))
                    .background(tab == p ? Theme.accent : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain).accessibilityLabel(p.name).accessibilityAddTraits(tab == p ? .isSelected : [])
            }
        }
    }
}

struct WatchingView: View {
    @EnvironmentObject private var app: AppModel
    @State private var resume: Target?
    var body: some View {
        let items = app.library.continueWatching
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if items.isEmpty { Message(icon: "play", heading: "Inget påbörjat än", text: "Det du börjar titta på hamnar här, med hur långt du kommit.").padding(.top, 100) }
                    ForEach(Kind.allCases.reversed()) { kind in
                        let some = items.filter { $0.target.title.kind == kind }
                        if !some.isEmpty {
                            Text(kind.label).font(Theme.display(26)).foregroundStyle(Theme.paper)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 216), spacing: 16)], alignment: .leading, spacing: 20) {
                                ForEach(some) { item in
                                    Button { resume = item.target } label: { ContinueCard(item: item) }.buttonStyle(.plain)
                                        .contextMenu { Button("Ta bort härifrån", role: .destructive) { app.removeFromContinue(item) } }
                                }
                            }
                        }
                    }
                }
                .padding(24)
            }
            .background(Theme.ink).navigationTitle("Tittar på")
        }
        .fullScreenCover(item: $resume) { SourcesView(target: $0, auto: app.preferences.autoPlay) }
    }
}

private struct DemoView: View {
    let screen: String
    private var film: Title {
        var t = Title(id: screen == "series" ? "tt0052520" : "tt0063350", kind: screen == "series" ? .series : .movie, name: screen == "series" ? "The Twilight Zone" : "Night of the Living Dead")
        t.year = screen == "series" ? "1959" : "1968"
        return t
    }
    var body: some View {
        switch screen {
        case "detail", "series": NavigationStack { DetailView(start: film) }
        case "sources": SourcesView(target: Target(title: film), auto: false)
        case "ipad": DockPreview()
        case "explore": ExploreView()
        case "profiles": ProfileScreen {}
        case "cloud": VStack(spacing: 0) { Dock(tab: .constant(.cloud)) {}; CloudView() }
        case "toplist": NavigationStack { ShelfView(shelf: Shelf(name: "Populära serier med bäst betyg", kind: .series, list: .rated)) }
        case "settings": SettingsView()
        case "packages": NavigationStack { PackagesView() }
        default: HomeView(openSettings: {})
        }
    }
}

private struct DockPreview: View {
    @State private var tab = Page.home
    var body: some View { HomeView(openSettings: {}).overlay(alignment: .top) { Dock(tab: $tab) {} } }
}
