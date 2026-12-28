import SwiftUI
import UserNotifications

/// Three shortcuts under the big picture on Home.
struct QuickRow: View {
    @State private var open: Extra?
    enum Extra: String, Identifiable, CaseIterable {
        case pick, calendar, stats
        var id: String { rawValue }
        var name: String { ["pick": "Pick for me", "calendar": "Calendar", "stats": "Stats"][rawValue]! }
        var icon: String { ["pick": "sparkles", "calendar": "calendar", "stats": "chart.bar.fill"][rawValue]! }
    }
    var body: some View {
        HStack(spacing: 10) {
            ForEach(Extra.allCases) { e in
                Button { open = e } label: {
                    Label(e.name, systemImage: e.icon).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(Theme.paper).padding(.horizontal, 12).frame(maxWidth: 230, minHeight: 46)
                        .liquidGlass(in: Capsule(), tint: e == .pick ? Theme.accent : nil)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
        .fullScreenCover(item: $open) { e in
            switch e {
            case .pick: PickView()
            case .calendar: CalendarView()
            case .stats: StatsView()
            }
        }
    }
}

/// A page on top of Home with a title and a close button.
private struct ExtraPage<C: View>: View {
    @Environment(\.dismiss) private var dismiss
    let name: String
    @ViewBuilder let content: () -> C
    var body: some View {
        NavigationStack {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.ink)
                .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
                .navigationDestination(for: Title.self) { DetailView(start: $0) }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: Pick for me

private struct PickView: View {
    @EnvironmentObject private var app: AppModel
    @State private var people = 1
    @State private var kind: Kind? = .movie
    @State private var minutes = 0
    @State private var mood = Mood.any
    @State private var deck: Deck?
    @State private var ready = true
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        ExtraPage(name: "Pick for me") {
            if let deck {
                if deck.finished { result(deck) } else if deck.waiting || !ready { pass(deck) } else { swipe(deck) }
            } else { setup }
        }
    }

    private var setup: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text("Swipe through a few suggestions. Watch with others? Pass the device around and see what you all said yes to.")
                    .foregroundStyle(Theme.dim)
                group("Who's watching?") {
                    ForEach(1..<5, id: \.self) { n in chip(n == 1 ? "Just me" : "\(n) people", n == 1 ? "person.fill" : "person.2.fill", people == n) { people = n } }
                }
                group("What?") {
                    chip("Movie", "film", kind == .movie) { kind = .movie }
                    chip("Series", "tv", kind == .series) { kind = .series }
                    chip("Either", "square.stack", kind == nil) { kind = nil }
                }
                group("How much time?") {
                    chip("Any length", "infinity", minutes == 0) { minutes = 0 }
                    chip("Under 45 min", "clock", minutes == 45) { minutes = 45 }
                    chip("Under 1h 40", "clock", minutes == 100) { minutes = 100 }
                    chip("Under 2 h", "clock", minutes == 120) { minutes = 120 }
                }
                group("What mood?") { ForEach(Mood.allCases) { m in chip(m.rawValue, m.icon, mood == m) { mood = m } } }
                if let error { Text(error).foregroundStyle(Theme.accent) }
                Button(busy ? "Looking…" : "Start") { start() }.buttonStyle(MainButton()).disabled(busy)
            }
            .padding(24).frame(maxWidth: 720).frame(maxWidth: .infinity)
        }
    }

    private func group<C: View>(_ name: String, @ViewBuilder _ chips: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(name).font(Theme.display(22)).foregroundStyle(Theme.paper)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 142), spacing: 10)], alignment: .leading, spacing: 10) { chips() }
        }
    }
    private func chip(_ name: String, _ icon: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(name, systemImage: icon).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(Theme.paper).frame(maxWidth: .infinity, minHeight: 48)
                .background(on ? Theme.accent : Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func start() {
        busy = true
        error = nil
        Task {
            do {
                let titles = try await app.suggestions(kind: kind, mood: mood, minutes: minutes == 0 ? nil : minutes)
                if titles.count < 3 { error = "Not enough to choose from. Try more time or another mood." } else { ready = true; deck = Deck(titles, people: people) }
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }

    private func swipe(_ now: Deck) -> some View {
        VStack(spacing: 18) {
            Text((now.people > 1 ? "Person \(now.person + 1)  ·  " : "") + "\(now.index + 1) of \(now.titles.count)").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.dim)
            ZStack {
                if let after = now.upcoming { CardFace(title: after).scaleEffect(0.95).opacity(0.5) }
                if let t = now.current { SwipeCard(title: t) { yes in deck?.vote(yes); if deck?.waiting == true { ready = false } }.id("\(now.person) \(t.id)") }
            }
            .frame(maxWidth: 420, maxHeight: .infinity)
            HStack(spacing: 40) {
                round("xmark", "No", Theme.panel) { deck?.vote(false); if deck?.waiting == true { ready = false } }
                round("heart.fill", "Yes", Theme.accent) { deck?.vote(true); if deck?.waiting == true { ready = false } }
            }
        }
        .padding(20)
    }
    private func round(_ icon: String, _ label: String, _ color: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.title.bold()).foregroundStyle(Theme.paper).frame(width: 72, height: 72).background(color, in: Circle()) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }

    private func pass(_ now: Deck) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "arrow.left.arrow.right.circle.fill").font(.system(size: 72)).foregroundStyle(Theme.accent)
            Text("Pass to person \(now.person + 2)").font(Theme.display(36)).foregroundStyle(Theme.paper)
            Text("Same titles, no peeking at the answers.").foregroundStyle(Theme.dim)
            Button("I'm ready") { deck?.nextPerson(); ready = true }.buttonStyle(MainButton()).frame(maxWidth: 320)
        }
        .padding(24)
    }

    private func result(_ now: Deck) -> some View {
        let match = !now.matches.isEmpty
        return ScrollView {
            VStack(spacing: 20) {
                Text(now.ranked.isEmpty ? "Nothing this time" : now.people == 1 ? "Your picks" : match ? "It's a match!" : "Closest to a match")
                    .font(Theme.display(44)).foregroundStyle(Theme.paper)
                if let best = now.ranked.first {
                    NavigationLink(value: best) { CardFace(title: best).frame(width: 260, height: 390) }.buttonStyle(.plain)
                    if now.people > 1 { Text("\(now.votes[best.id] ?? 0) of \(now.people) said yes").foregroundStyle(Theme.dim) }
                    NavigationLink(value: best) { Text("Open \(best.name)").lineLimit(1) }.buttonStyle(MainButton()).frame(maxWidth: 360)
                    if !app.library.isListed(best) { Button("Add to my list") { app.toggleList(best) }.buttonStyle(MainButton(filled: false)).frame(maxWidth: 360) }
                } else { Text("Nobody said yes to anything. Try a new round.").foregroundStyle(Theme.dim) }
                Button("New round") { deck = nil }.buttonStyle(MainButton(filled: false)).frame(maxWidth: 360)
                if now.ranked.count > 1 { PosterRow(heading: "Also liked", titles: Array(now.ranked.dropFirst())) }
            }
            .padding(.vertical, 24).frame(maxWidth: .infinity)
        }
    }
}

private struct CardFace: View {
    let title: Title
    var body: some View {
        Color.clear
            .background { ZStack { Theme.panel; Picture(address: title.poster?.replacingOccurrences(of: "/poster/small/", with: "/poster/medium/")) } }
            .overlay { LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: .black.opacity(0.92), location: 1)], startPoint: .top, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title.name).font(Theme.display(28)).foregroundStyle(Theme.paper).lineLimit(2)
                    FactLine(title: title)
                    if let text = title.overview { Text(text).font(.footnote).foregroundStyle(Theme.paper.opacity(0.85)).lineLimit(3) }
                }
                .padding(18)
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

private struct SwipeCard: View {
    let title: Title
    let vote: (Bool) -> Void
    @State private var moved: CGFloat = 0
    var body: some View {
        CardFace(title: title)
            .overlay(alignment: moved > 0 ? .topLeading : .topTrailing) {
                Image(systemName: moved > 0 ? "heart.fill" : "xmark").font(.system(size: 44, weight: .black)).foregroundStyle(moved > 0 ? Theme.accent : Theme.paper)
                    .padding(22).opacity(Double(min(abs(moved) / 90, 1)))
            }
            .offset(x: moved)
            .rotationEffect(.degrees(Double(moved) / 22))
            .gesture(DragGesture(minimumDistance: 8)
                .onChanged { moved = $0.translation.width }
                .onEnded { v in
                    guard abs(v.translation.width) > 110 else { return withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { moved = 0 } }
                    let yes = v.translation.width > 0
                    withAnimation(.easeOut(duration: 0.18)) { moved = yes ? 900 : -900 }
                    Task { try? await Task.sleep(nanoseconds: 170_000_000); vote(yes) }
                })
            .accessibilityElement(children: .ignore).accessibilityLabel(title.name)
    }
}

// MARK: Calendar

private struct CalendarView: View {
    @EnvironmentObject private var app: AppModel
    @State private var airings: [Airing] = []
    @State private var loading = true
    @State private var blocked = false
    private var days: [(Date, [Airing])] {
        Dictionary(grouping: airings) { Calendar.current.startOfDay(for: $0.reminder()) }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
    var body: some View {
        ExtraPage(name: "Calendar") {
            List {
                Section {
                    Toggle("Tell me when new episodes air", isOn: Binding(get: { app.preferences.episodeAlerts }, set: { turn($0) }))
                } footer: { Text(blocked ? "Notifications are turned off for Sync. Turn them on in the Settings app." : "For series in your list and those you are watching.") }
                if loading { HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear) }
                else if airings.isEmpty { Text("No new episodes in the next three months. Add series to your list to follow them here.").foregroundStyle(Theme.dim) }
                ForEach(days, id: \.0) { day, list in
                    Section(name(day)) {
                        ForEach(list) { a in
                            NavigationLink(value: a.title) {
                                HStack(spacing: 14) {
                                    Color.clear.frame(width: 100, height: 57).background { ZStack { Theme.panel; Picture(address: a.episode.thumbnail ?? a.title.background) } }
                                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(a.title.name).font(.headline).foregroundStyle(Theme.paper).lineLimit(1)
                                        Text("\(a.episode.code) · \(a.episode.name)").font(.subheadline).foregroundStyle(Theme.dim).lineLimit(1)
                                    }
                                    Spacer()
                                    if a.date <= Date() { Text("Out").font(.caption.bold()).foregroundStyle(Theme.paper).padding(.horizontal, 9).padding(.vertical, 4).background(Theme.accent, in: Capsule()) }
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden).readableRows()
        }
        .task {
            airings = await app.airings()
            loading = false
            if app.preferences.episodeAlerts { await Reminders.schedule(airings) }
        }
    }
    private func name(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInTomorrow(day) { return "Tomorrow" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
    private func turn(_ on: Bool) {
        blocked = false
        guard on else { app.preferences.episodeAlerts = false; Reminders.clear(); return }
        Task {
            guard await Reminders.allowed() else { blocked = true; return }
            app.preferences.episodeAlerts = true
            await Reminders.schedule(airings)
        }
    }
}

/// Notifications made on the device. No server knows what you follow.
enum Reminders {
    static func allowed() async -> Bool { (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false }
    static func clear() { UNUserNotificationCenter.current().removeAllPendingNotificationRequests() }
    static func schedule(_ airings: [Airing]) async {
        clear()
        // The system keeps at most 64 at a time. They are refreshed every time the app starts.
        for a in airings.filter({ $0.reminder() > Date() }).prefix(60) {
            let note = UNMutableNotificationContent()
            note.title = a.title.name
            note.body = "\(a.episode.code) \(a.episode.name) airs today."
            note.sound = .default
            let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: a.reminder())
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: a.id, content: note, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
        }
    }
}

// MARK: Statistics

private struct StatsView: View {
    @EnvironmentObject private var app: AppModel
    var body: some View {
        let stats = Stats(app.library.history ?? [])
        ExtraPage(name: "Stats") {
            ScrollView {
                if stats.minutes == 0 {
                    Message(icon: "chart.bar", heading: "Nothing to count yet", text: "Finish a movie or an episode and your numbers show up here. They stay on this device.").padding(.top, 100)
                } else {
                    VStack(alignment: .leading, spacing: 28) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(length(stats.minutes)).font(Theme.display(76)).foregroundStyle(Theme.accent).lineLimit(1).minimumScaleFactor(0.5)
                            Text("watched by \(app.profile.name)").font(.title3).foregroundStyle(Theme.dim)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                            tile("\(stats.movies)", stats.movies == 1 ? "movie" : "movies")
                            tile("\(stats.episodes)", stats.episodes == 1 ? "episode" : "episodes")
                            tile("\(stats.streak)", "days in a row")
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Last seven days").font(Theme.display(24)).foregroundStyle(Theme.paper)
                            HStack(alignment: .bottom, spacing: 10) {
                                ForEach(0..<7, id: \.self) { i in
                                    VStack(spacing: 6) {
                                        Text(stats.week[i] == 0 ? " " : length(stats.week[i])).font(.caption2.monospacedDigit()).foregroundStyle(Theme.dim).lineLimit(1).minimumScaleFactor(0.6)
                                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(i == 6 ? Theme.accent : Color(hex: 0x4A4A4A))
                                            .frame(height: max(4, 130 * CGFloat(stats.week[i]) / CGFloat(max(stats.week.max() ?? 1, 1))))
                                        Text(day(i)).font(.caption).foregroundStyle(Theme.dim)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .accessibilityElement(children: .ignore).accessibilityLabel("\(day(i)), \(length(stats.week[i]))")
                                }
                            }
                            .frame(height: 180, alignment: .bottom)
                        }
                        if !stats.genres.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Favorite genres").font(Theme.display(24)).foregroundStyle(Theme.paper)
                                ForEach(stats.genres, id: \.name) { g in
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack { Text(g.name).foregroundStyle(Theme.paper); Spacer(); Text(length(g.minutes)).foregroundStyle(Theme.dim).monospacedDigit() }
                                        Bar(value: Double(g.minutes) / Double(max(stats.genres[0].minutes, 1)))
                                    }
                                }
                            }
                        }
                        if let f = stats.favorite { Text("Most watched series: \(f.name), \(f.episodes) \(f.episodes == 1 ? "episode" : "episodes").").foregroundStyle(Theme.dim) }
                    }
                    .padding(24).frame(maxWidth: 720).frame(maxWidth: .infinity)
                }
            }
        }
    }
    private func tile(_ number: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(number).font(Theme.display(38)).foregroundStyle(Theme.paper)
            Text(text).font(.subheadline).foregroundStyle(Theme.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    private func length(_ m: Int) -> String { m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min" }
    private func day(_ i: Int) -> String { (Calendar.current.date(byAdding: .day, value: i - 6, to: Date()) ?? Date()).formatted(.dateTime.weekday(.abbreviated)) }
}
