import SwiftUI
import UserNotifications

@main
struct SpolaApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var app = AppModel()
    @StateObject private var dock = DockState()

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
                .environmentObject(dock)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var dock: DockState
    @State private var tab = Page.home
    @State private var visited: Set<Page> = []
    @Environment(\.horizontalSizeClass) private var width
    @State private var choosing: Bool?
    /// The profile the tabs were opened for. New colours draw them anew without leaving the page.
    @State private var opened: String?
    @State private var left: Date?
    @Environment(\.scenePhase) private var phase
    @State private var starting = UserDefaults.standard.string(forKey: "demo") == nil
    /// Set by the build script to open a certain screen for a picture.
    private let demo = UserDefaults.standard.string(forKey: "demo").flatMap { $0 == "switch" ? nil : $0 }

    var body: some View {
        let _ = Theme.use(demo.flatMap { _ in UserDefaults.standard.string(forKey: "theme") } ?? app.preferences.theme)
        Group {
            if let demo { DemoView(screen: demo) } else if choosing ?? (app.profiles.count > 1 || app.isLocked(app.profile)) { ProfileScreen { opened = nil; choosing = false } }
            else {
                tabs.id("\(app.profile.id) \(app.preferences.theme)").onAppear {
                    if opened != "\(app.profile.id)" { tab = Page(rawValue: app.preferences.startPage) ?? .home }
                    if !Page.shown(app.profile).contains(tab) { tab = .home }
                    opened = "\(app.profile.id)"
                    visited = [tab]
                }
            }
        }
        .tint(Theme.control)
        .overlay { if starting { StartAnimation { withAnimation(.easeOut(duration: 0.35)) { starting = false } }.transition(.opacity) } }
        .onAppear { Orientation.rest(app.preferences.rotation) }
        .onChange(of: phase) { new in
            if new == .background { left = Date() }
            if new == .active {
                if let left, Date().timeIntervalSince(left) > 300, app.isLocked(app.profile) { choosing = true }
                left = nil
            }
        }
        .onChange(of: app.preferences.rotation) { Orientation.rest($0) }
        .task {
            if UserDefaults.standard.string(forKey: "demo") == "switch" {
                // The build script checks that new colours leave you on the same page.
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                tab = .settings
                SettingsPage.back = .theme
                app.preferences.theme = "hulu"
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                SettingsPage.back = .theme
                app.preferences.theme = "paramount"
            }
            // Version 2.0 to 2.2 could set episode alerts. The calendar is gone, so they must not go off.
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await app.packages.warmUp()
            await app.updateIMDb()
        }
        .alert(app.notice ?? "", isPresented: Binding(get: { app.notice != nil }, set: { if !$0 { app.notice = nil } })) { Button("OK") {} }
    }

    @ViewBuilder private var tabs: some View {
        if width == .regular {
            // Every page runs full height under the floating dock. Only a soft shade keeps the clock readable.
            // Pages you have been to stay as you left them, instead of loading from the start again.
            ZStack {
                ForEach(Page.shown(app.profile).filter { $0 == tab || visited.contains($0) }) { p in
                    page(p).opacity(p == tab ? 1 : 0).allowsHitTesting(p == tab).accessibilityHidden(p != tab).zIndex(p == tab ? 1 : 0)
                }
            }
            .animation(.easeOut(duration: 0.2), value: tab)
            .onAppear { visited.insert(tab) }
            .onChange(of: tab) { visited.insert($0); dock.set(false) }
            .overlay(alignment: .top) {
                ZStack(alignment: .top) {
                    if tab != .home {
                        LinearGradient(colors: [Theme.ink.opacity(0.9), Theme.ink.opacity(0)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 44).ignoresSafeArea(edges: .top).allowsHitTesting(false)
                    }
                    if !dock.hidden { Dock(tab: Binding(get: { tab }, set: { new in
                        // A tap on the page you are on goes back to its start.
                        if new == tab { dock.again(new) } else { tab = new }
                    })) { choosing = true }.transition(.move(edge: .top).combined(with: .opacity)) }
                }
            }
        } else {
            TabView(selection: Binding(get: { tab == .watching ? .home : tab }, set: { tab = $0 })) {
                ForEach(Page.shown(app.profile).filter { $0 != .watching }) { p in page(p).tabItem { Label(p.name, systemImage: p.icon) }.tag(p) }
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
        case .settings: SettingsView(switchProfile: { choosing = true })
        }
    }
}

enum Page: String, CaseIterable, Identifiable {
    case home, watching, explore, list, cloud, settings
    /// Children get neither the cloud, which holds everything the grown-ups have, nor the settings.
    static func shown(_ p: Profile) -> [Page] { allCases.filter { !p.isKids || ($0 != .cloud && $0 != .settings) } }
    var id: String { rawValue }
    var name: String { ["home": "Home", "watching": "Watching", "explore": "Explore", "list": "My list", "cloud": "Cloud", "settings": "Settings"][rawValue]! }
    /// Outlined normally, filled for the page you are on. The magnifying glass has no filled version.
    var icon: String { ["home": "house", "watching": "play.tv", "explore": "magnifyingglass", "list": "bookmark", "cloud": "cloud", "settings": "gearshape"][rawValue]! }
    var chosenIcon: String { self == .explore ? icon : icon + ".fill" }
}

/// The dock steps aside while you scroll down, and returns when you scroll up or reach the top.
@MainActor
final class DockState: ObservableObject {
    @Published private(set) var hidden = false
    /// Counts taps on the page that is already open.
    @Published private(set) var taps: [Page: Int] = [:]
    func again(_ page: Page) { taps[page, default: 0] += 1 }
    func set(_ value: Bool) {
        guard value != hidden else { return }
        withAnimation(.easeOut(duration: 0.25)) { hidden = value }
    }
    func scrolled(from old: ScrollSpot, to new: ScrollSpot) {
        if new.y < 30 { return set(false) }
        // A turned iPad or freshly loaded titles also move things. Only react to the person scrolling.
        guard old.height == new.height, old.content == new.content, new.content > new.height + 200 else { return }
        let step = new.y - old.y
        if step > 3 { set(true) } else if step < -5, new.y + new.height < new.content - 100 { set(false) }
    }
}

struct ScrollSpot: Equatable { var y: CGFloat; var height: CGFloat; var content: CGFloat }

private struct MovesDock: ViewModifier {
    @EnvironmentObject private var dock: DockState
    func body(content: Content) -> some View {
        Group {
            if #available(iOS 18.0, *) {
                content.onScrollGeometryChange(for: ScrollSpot.self) { g in
                    ScrollSpot(y: g.contentOffset.y + g.contentInsets.top, height: g.containerSize.height, content: g.contentSize.height)
                } action: { old, new in dock.scrolled(from: old, to: new) }
            } else { content }
        }
        .onAppear { dock.set(false) }
    }
}

private struct BackToStart: ViewModifier {
    @EnvironmentObject private var dock: DockState
    let page: Page
    @Binding var path: NavigationPath
    func body(content: Content) -> some View { content.onChange(of: dock.taps[page]) { _ in path = NavigationPath() } }
}

private struct WithoutDock: ViewModifier {
    @EnvironmentObject private var dock: DockState
    func body(content: Content) -> some View { content.onAppear { dock.set(true) } }
}

/// The large heading of a page. It scrolls away with the content and starts below the dock.
struct PageTitle: View {
    @Environment(\.horizontalSizeClass) private var width
    let name: String
    var body: some View {
        Text(name).font(Theme.display(width == .regular ? 52 : 40)).foregroundStyle(Theme.paper)
            .padding(.top, width == .regular ? 64 : 8)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// Put directly on a page's vertical scroll view or list.
    func movesDock() -> some View { modifier(MovesDock()) }
    func backToStart(_ page: Page, _ path: Binding<NavigationPath>) -> some View { modifier(BackToStart(page: page, path: path)) }
    /// For pages with their own title bar and back button, where the dock would be in the way.
    func withoutDock() -> some View { modifier(WithoutDock()) }
}

/// The iPad's menu: a floating glass dock at the top, icons only. Home scrolls underneath it.
private struct Dock: View {
    @EnvironmentObject private var app: AppModel
    @Namespace private var space
    @Binding var tab: Page
    let switchProfile: () -> Void
    var body: some View {
        HStack(spacing: 4) {
            Button(action: switchProfile) { ProfileMark(profile: app.profile, size: 30).clipShape(Circle()).frame(width: 46, height: 44) }
                .buttonStyle(Press()).accessibilityLabel("Switch profile, \(app.profile.name)")
            ForEach(Page.shown(app.profile)) { p in
                Button { withAnimation(.spring(response: 0.36, dampingFraction: 0.72)) { tab = p } } label: {
                    Image(systemName: tab == p ? p.chosenIcon : p.icon).font(.system(size: 17, weight: tab == p ? .bold : .semibold)).swapSymbol()
                        .foregroundStyle(Theme.paper.opacity(tab == p ? 1 : 0.75))
                        .frame(width: 48, height: 44)
                        .background {
                            // A brighter drop of glass marks the page you are on.
                            if tab == p { Color.clear.frame(width: 38, height: 38).liquidGlass(in: Circle(), tint: .white.opacity(0.24)).matchedGeometryEffect(id: "chosen", in: space) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(Press()).accessibilityLabel(p.name).accessibilityAddTraits(tab == p ? .isSelected : [])
            }
        }
        .padding(.horizontal, 5)
        .liquidGlass(in: Capsule())
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
    }
}

struct WatchingView: View {
    @Environment(\.horizontalSizeClass) private var width
    @EnvironmentObject private var app: AppModel
    @State private var resume: Target?
    var body: some View {
        let items = app.library.continueWatching.filter { app.allows($0.target.title) }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    PageTitle(name: "Watching")
                    if items.isEmpty { Message(icon: "play", heading: "Nothing started yet", text: "What you start watching shows up here, with how far you got.").padding(.top, 100) }
                    ForEach(Kind.allCases.reversed()) { kind in
                        let some = items.filter { $0.target.title.kind == kind }
                        if !some.isEmpty {
                            Text(kind.label).font(Theme.display(26)).foregroundStyle(Theme.paper)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: ContinueCard.size(width == .regular).width), spacing: 16)], alignment: .leading, spacing: 20) {
                                ForEach(some) { item in
                                    Button { resume = item.target } label: { ContinueCard(item: item) }.buttonStyle(Press())
                                        .contextMenu { Button("Remove from here", role: .destructive) { app.removeFromContinue(item) } }
                                }
                            }
                        }
                    }
                }
                .pageSides().padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .movesDock()
            .background(Theme.ink).toolbar(.hidden, for: .navigationBar)
        }
        .fullScreenCover(item: $resume) { SourcesView(target: $0, auto: app.preferences.autoPlay) }
    }
}

private struct DemoView: View {
    @EnvironmentObject private var app: AppModel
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
        case "cloud": CloudView().overlay(alignment: .top) { Dock(tab: .constant(.cloud)) {} }
        case "toplist": NavigationStack { ShelfView(shelf: .catalog("Top rated popular series", .series, .rated)) }
        case "settings": SettingsView()
        case "pin": PinView(profile: Profile(id: "demo", name: "Daniel", color: 0, avatar: "fox"), purpose: .open) { _ in }
        case "themes": NavigationStack { SettingsPage.theme.page.scrollContentBackground(.hidden).background(Theme.ink) }
        case "packages": NavigationStack { PackagesView() }
        case "rows":
            List {
                ForEach(["Some.Film.2024.2160p.UHD.BluRay.REMUX.DV.HDR10.HEVC.TrueHD.7.1.Atmos-GROUP.mkv", "Some.Film.2024.1080p.WEB-DL.DDP5.1.H.264.MULTi-GROUP.mkv", "Some Film 2024 720p"], id: \.self) { name in
                    SourceRow(source: Source(provider: "My cloud", url: name, name: name, kind: "direct", size: Double(name.count) * 400_000_000, seeders: 12, info: name + " 🇸🇪 🇬🇧"), minutes: 120)
                        .listRowBackground(Theme.ink).listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain).background(Theme.ink)
        case "player": PlayerDemo(start: 105, auto: true)
        case "playerend": PlayerDemo(start: 330, auto: false)
        case "playernext": PlayerDemo(start: 330, auto: true)
        case "kids", "kidsfind":
            Group {
                if app.profile.isKids {
                    if screen == "kids" { HomeView(openSettings: {}).overlay(alignment: .top) { if UIDevice.current.userInterfaceIdiom == .pad { Dock(tab: .constant(.home)) {} } } } else { ExploreView() }
                } else { Color.black }
            }
            .onAppear { app.select(Profile(id: "kidsdemo", name: "Kid", color: 1, avatar: "panda", kids: true)) }
        case "person":
            NavigationStack {
                PersonView(person: Person(id: "1", name: "Duane Jones", role: "Ben", photo: nil),
                           page: PersonPage(about: "An example text for the build script. It is long enough to take up a few lines on the screen, so that the button for reading more has something to do. The real text comes from TMDB when it is connected.", facts: [("Born", "1937-04-11"), ("From", "New York City")], photo: nil, titles: [film]))
            }
        case "cast":
            NavigationStack { ScrollView { PeopleRow(people: ["Duane Jones", "Judith O'Dea", "Karl Hardman", "Marilyn Eastman"].map { Person(id: $0, name: $0, role: "Role", photo: nil) }).padding(.top, 80) }.background(Theme.ink) }
        case "editkids": ProfileScreen {}
        case "lying": HomeView(openSettings: {}).onAppear { app.preferences.posterStyle = "lying" }
        case "lyinglist": NavigationStack { ShelfView(shelf: .catalog("Top rated popular series", .series, .rated)) }.onAppear { app.preferences.posterStyle = "lying" }
        case "wide":
            SettingsView().overlay(alignment: .top) { Dock(tab: .constant(.settings)) {} }
                .task { try? await Task.sleep(nanoseconds: 2_000_000_000); Orientation.set(.landscape, lock: false) }
        default: HomeView(openSettings: {})
        }
    }
}

/// Plays the build script's own test clip, and moves the subtitles after a while.
private struct PlayerDemo: View {
    @EnvironmentObject private var app: AppModel
    @State private var ready = false
    let start: Double
    let auto: Bool
    private func target(_ n: Int) -> Target { Target(title: show, episode: Episode(season: 1, number: n, name: "Episode \(n)")) }
    private let show = Title(id: "tt1727587", kind: .series, name: "Test")
    var body: some View {
        Group {
            if ready {
                PlayerScreen(stream: Stream(url: "http://127.0.0.1:8099/clip.mkv", name: "Test"), native: false, target: target(1), full: show, next: target(2)) { result in print("PLAYER RESULT \(result) position \(app.library.watched) \(String(describing: app.library.upNext(show)?.number))"); ready = false }
            } else { Color.black }
        }
        .onAppear {
            app.preferences.subtitleLanguage = "eng"
            app.preferences.subtitleLift = 0
            app.preferences.autoNext = auto
            app.report(target(1), position: start, duration: 400, full: show)
            ready = true
        }
    }
}

private struct DockPreview: View {
    @State private var tab = Page.home
    var body: some View { HomeView(openSettings: {}).overlay(alignment: .top) { Dock(tab: $tab) {} } }
}
