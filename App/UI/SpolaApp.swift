import SwiftUI

@main
struct SpolaApp: App {
    @StateObject private var app = AppModel()

    init() {
        URLCache.shared = URLCache(memoryCapacity: 40_000_000, diskCapacity: 400_000_000)
        // iOS 26 and later draw their own glass bars, and a custom look would switch that off.
        if #unavailable(iOS 26.0) {
            let bar = UINavigationBarAppearance()
            bar.configureWithTransparentBackground()
            bar.backgroundEffect = UIBlurEffect(style: .systemChromeMaterialDark)
            UINavigationBar.appearance().standardAppearance = bar
        }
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
    /// Outlined normally, filled for the page you are on. The magnifying glass has no filled version.
    var icon: String { ["home": "house", "watching": "play.tv", "explore": "magnifyingglass", "list": "bookmark", "cloud": "cloud", "settings": "gearshape"][rawValue]! }
    var chosenIcon: String { self == .explore ? icon : icon + ".fill" }
}

/// The iPad's menu: a floating glass dock at the top, icons only. Home scrolls underneath it.
private struct Dock: View {
    @EnvironmentObject private var app: AppModel
    @Namespace private var space
    @Binding var tab: Page
    let switchProfile: () -> Void
    var body: some View {
        HStack(spacing: 4) {
            Button(action: switchProfile) { ProfileMark(profile: app.profile, size: 38).clipShape(Circle()).frame(width: 54, height: 48) }
                .buttonStyle(.plain).accessibilityLabel("Byt profil, \(app.profile.name)")
            ForEach(Page.allCases) { p in
                Button { withAnimation(.easeOut(duration: 0.25)) { tab = p } } label: {
                    Image(systemName: tab == p ? p.chosenIcon : p.icon).font(.system(size: 20, weight: tab == p ? .bold : .semibold))
                        .foregroundStyle(Theme.paper.opacity(tab == p ? 1 : 0.8))
                        .frame(width: 58, height: 48)
                        .background { if tab == p { Capsule().fill(Theme.accent).matchedGeometryEffect(id: "chosen", in: space) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).accessibilityLabel(p.name).accessibilityAddTraits(tab == p ? .isSelected : [])
            }
        }
        .padding(6)
        .liquidGlass(in: Capsule())
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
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
