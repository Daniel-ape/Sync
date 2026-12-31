import AVKit
import SwiftUI
import VLCKitSPM

enum PlayerResult { case closed, next, previous, failed(String) }

struct PlayerScreen: View {
    @EnvironmentObject private var app: AppModel
    let stream: Stream
    let native: Bool
    let target: Target
    let full: Title
    let next: Target?
    var previous: Target? = nil
    let finish: (PlayerResult) -> Void

    var body: some View {
        Group {
            if native { NativePlayerScreen(stream: stream, target: target, full: full, finish: finish) }
            else { VLCPlayerScreen(stream: stream, target: target, full: full, next: next, previous: previous, subtitleSize: app.preferences.subtitleSize, lift: app.preferences.subtitleLift, finish: finish) }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            Orientation.set(.landscape, lock: true)
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            Orientation.rest(app.preferences.rotation)
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
    }
}

/// Which way the screen may turn. The player is always lying down, the rest follows the person's setting.
@MainActor
enum Orientation {
    private(set) static var mask: UIInterfaceOrientationMask = .all
    fileprivate(set) static var locked = false
    private static var turn = 0

    static func rest(_ choice: String) {
        switch choice {
        case "portrait": set(.portrait, lock: true)
        case "landscape": set(.landscape, lock: true)
        default: set(UIDevice.current.userInterfaceIdiom == .phone ? .allButUpsideDown : .all, lock: false)
        }
    }

    static func set(_ mask: UIInterfaceOrientationMask, lock: Bool) {
        self.mask = mask
        turn += 1
        let mine = turn
        if locked { locked = false; refresh(lock: true) }
        refresh(lock: false)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        // Asking for a turn while the app is still opening can leave the whole screen black, so only ask when it is needed.
        if let scene, !fits(scene.interfaceOrientation, mask) { scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in } }
        // An iPhone follows the mask. On newer iPads an app can only ask to stay the way it is, so turn first and lock after.
        guard lock, UIDevice.current.userInterfaceIdiom == .pad else { return }
        Task {
            // At start, wait until the app is open and drawn.
            try? await Task.sleep(nanoseconds: opened ? 900_000_000 : 3_000_000_000)
            opened = true
            guard mine == turn, scene?.activationState != .background else { return }
            locked = true
            refresh(lock: true)
        }
    }

    private static var opened = false

    private static func fits(_ now: UIInterfaceOrientation, _ mask: UIInterfaceOrientationMask) -> Bool {
        switch now {
        case .portrait: return mask.contains(.portrait)
        case .portraitUpsideDown: return mask.contains(.portraitUpsideDown)
        case .landscapeLeft: return mask.contains(.landscapeLeft)
        case .landscapeRight: return mask.contains(.landscapeRight)
        default: return true
        }
    }

    private static func refresh(lock: Bool) {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            var screen = scene.windows.first { $0.isKeyWindow }?.rootViewController
            while let s = screen {
                s.setNeedsUpdateOfSupportedInterfaceOrientations()
                // New in iOS 26, so it is looked up by name.
                let update = NSSelectorFromString("setNeedsUpdateOfPrefersInterfaceOrientationLocked")
                if lock, s.responds(to: update) { s.perform(update) }
                screen = s.presentedViewController
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // SwiftUI has no way to ask for the lock in iOS 26 and later, so every screen answers with our setting.
        if let method = class_getInstanceMethod(UIViewController.self, NSSelectorFromString("prefersInterfaceOrientationLocked")) {
            let answer: @convention(block) (AnyObject) -> Bool = { _ in MainActor.assumeIsolated { Orientation.locked } }
            method_setImplementation(method, imp_implementationWithBlock(answer))
        }
        return true
    }
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Orientation.mask }
}

struct Track: Identifiable, Equatable { var id: Int; var name: String }

/// Wraps VLC, which plays MKV, HEVC, DTS and the other formats Apple's own player refuses.
final class VLCModel: NSObject, ObservableObject, VLCMediaPlayerDelegate {
    enum Phase: Equatable { case loading, playing, paused, ended, failed }
    @Published var phase = Phase.loading
    @Published var time = 0.0
    @Published var duration = 0.0
    @Published var audio: [Track] = []
    @Published var subtitles: [Track] = []
    @Published var audioID = -1
    @Published var subtitleID = -1
    /// Intro, recap and credits, when the file has chapters that say so.
    @Published private(set) var parts: [(part: Chapter.Part, chapter: Chapter)] = []
    /// What the person asked for. VLC reports late, so the button follows this and not VLC.
    @Published private(set) var wantsPlay = true
    private(set) var player: VLCMediaPlayer
    private let size: Int
    private let screen: Double
    @Published private(set) var lift: Int
    private var delay = 0
    private var startAt: Double?
    private var stream: Stream?
    private var added: [URL] = []
    private var speed = 1.0
    /// Sleep timer: a time to pause at, or the end of what is playing.
    @Published var sleepAt: Date?
    @Published var sleepAtEnd = false
    private var lastTick = Date()
    private var lastReopen = Date.distantPast
    private var closed = false
    private var restoring = false
    /// True while the picture stands still and waits for more of the file.
    @Published private(set) var stalled = false
    private var opened = Date()
    private var soughtTo: (goal: Double, at: Date)?
    private var watch: Timer?
    private var checked = Date()

    /// VLC counts backwards here: a lower number gives larger text.
    /// `screen` is the height of the lying screen in its own pixels, which is how VLC counts distances.
    init(subtitleSize: Int, lift: Int, screen: Double) {
        size = subtitleSize
        self.screen = screen
        self.lift = lift
        player = VLCModel.make(subtitleSize, lift, screen)
        super.init()
    }
    private static func make(_ size: Int, _ lift: Int, _ screen: Double) -> VLCMediaPlayer {
        var options = ["--freetype-rel-fontsize=\(size)",
                       // White text on a solid black box.
                       "--freetype-color=16777215", "--freetype-background-color=0", "--freetype-background-opacity=255"]
        if lift > 0 { options.append("--sub-margin=\(Int(screen) * lift / 100)") }
        let player: VLCMediaPlayer = VLCMediaPlayer(options: options)
        if UserDefaults.standard.string(forKey: "demo") != nil { player.libraryInstance.debugLogging = true }
        return player
    }

    /// VLC reads the position only when it starts, so the film is opened again at the same place.
    func moveSubtitles(_ lift: Int) {
        guard lift != self.lift, !closed else { return }
        self.lift = lift
        delay = player.currentVideoSubTitleDelay
        let old = player, view = old.drawable
        old.delegate = nil
        reopen {
            old.drawable = nil
            self.player = VLCModel.make(self.size, lift, self.screen)
            self.player.drawable = view
        }
    }

    func open(_ stream: Stream, at position: Double?) {
        self.stream = stream
        guard let url = Web.url(stream.url) else { phase = .failed; return }
        let media = VLCMedia(url: url)
        media.addOption(":network-caching=3000")
        for (name, value) in stream.headers ?? [:] {
            if name.lowercased() == "referer" { media.addOption(":http-referrer=\(value)") }
            if name.lowercased() == "user-agent" { media.addOption(":http-user-agent=\(value)") }
        }
        startAt = position
        opened = Date()
        lastTick = Date()
        player.delegate = self
        player.media = media
        player.play()
        checked = Date()
        if watch == nil { watch = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.check() } }
    }

    /// VLC can wait for ever on a server that has gone quiet. This notices, tries once more, and then gives up.
    private func check() {
        // The app was asleep. That silence was not the server's.
        if Date().timeIntervalSince(checked) > 5 { lastTick = Date(); opened = Date() }
        checked = Date()
        guard !closed, wantsPlay, phase == .playing || phase == .loading else { if stalled { stalled = false }; return }
        let quiet = Date().timeIntervalSince(lastTick)
        let still = phase == .playing && quiet > 1.5
        if still != stalled { stalled = still }
        if phase == .loading, Date().timeIntervalSince(opened) > 45 { phase = .failed }
        else if phase == .playing, quiet > 25 {
            if Date().timeIntervalSince(lastReopen) > 60 { reopen() } else { phase = .failed }
        }
    }

    func close() {
        closed = true
        watch?.invalidate()
        watch = nil
        wantsPlay = false
        player.delegate = nil
        // Stopping can wait on the network, so it must not hold up the way back.
        let old = player
        DispatchQueue.global(qos: .userInitiated).async {
            old.stop()
            DispatchQueue.main.async { old.drawable = nil }
        }
    }

    func toggle() { if wantsPlay { pause() } else { resume() } }
    func pause() {
        wantsPlay = false
        player.pause()
        if phase == .playing { phase = .paused }
    }
    func resume() {
        guard !closed else { return }
        wantsPlay = true
        // A server often hangs up during a long pause. Then the file has to be opened again.
        if player.state == .stopped || player.state == .ended || player.state == .error { return reopen() }
        player.play()
        if phase == .paused { phase = .playing }
        lastTick = Date()
        let asked = lastTick
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.wantsPlay, !self.closed, self.lastTick <= asked, self.lastReopen < asked else { return }
            self.reopen()
        }
    }
    /// Opens the same file again and goes back to where it was.
    private func reopen(_ prepare: (() -> Void)? = nil) {
        guard let stream, !closed else { return }
        lastReopen = Date()
        restoring = true
        phase = .loading
        let old = player, position = time
        DispatchQueue.global(qos: .userInitiated).async {
            old.stop()
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.closed else { return }
                prepare?()
                self.open(stream, at: position > 1 ? position : nil)
                if !self.wantsPlay { self.phase = .paused }
            }
        }
    }
    /// Sound, subtitles and speed are forgotten when a file is opened again.
    private func restore() {
        guard restoring else { return }
        restoring = false
        let sound = audioID, text = subtitleID, delay = delay
        for file in added { _ = player.addPlaybackSlave(file, type: .subtitle, enforce: true) }
        if speed != 1 { player.rate = Float(speed) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, !self.closed else { return }
            if sound >= 0 { self.pickAudio(sound) }
            self.pickSubtitle(text)
            if delay != 0 { self.player.currentVideoSubTitleDelay = delay }
        }
    }
    func seek(_ seconds: Double) {
        let goal = max(0, duration > 0 ? min(seconds, duration - 2) : seconds)
        player.time = VLCTime(int: Int32(goal * 1000))
        time = goal
        soughtTo = (goal, Date())
        lastTick = Date()
    }
    func pickAudio(_ id: Int) { player.currentAudioTrackIndex = Int32(id); audioID = id }
    func pickSubtitle(_ id: Int) { player.currentVideoSubTitleIndex = Int32(id); subtitleID = id }
    func addSubtitle(_ file: URL) { added.append(file); _ = player.addPlaybackSlave(file, type: .subtitle, enforce: true) }
    func setSpeed(_ speed: Double) { self.speed = speed; player.rate = Float(speed) }

    func fetch(_ s: Subtitle) async throws {
        guard let url = Web.url(s.url) else { throw EngineError("The subtitle has an invalid address") }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { throw EngineError("The subtitle could not be downloaded") }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(s.lang)-\(UUID().uuidString.prefix(6)).srt")
        try data.write(to: file)
        await MainActor.run { addSubtitle(file) }
    }

    func shiftSubtitles(_ seconds: Double) { player.currentVideoSubTitleDelay += Int(seconds * 1_000_000); delay = player.currentVideoSubTitleDelay }
    var subtitleShift: Double { Double(player.currentVideoSubTitleDelay) / 1_000_000 }

    func readTracks() {
        func tracks(_ names: [Any], _ ids: [Any]) -> [Track] {
            zip(ids, names).compactMap { id, name in
                guard let id = (id as? NSNumber)?.intValue, id >= 0 else { return nil }
                return Track(id: id, name: name as? String ?? "Track \(id)")
            }
        }
        audio = tracks(player.audioTrackNames, player.audioTrackIndexes)
        subtitles = tracks(player.videoSubTitlesNames, player.videoSubTitlesIndexes)
        audioID = Int(player.currentAudioTrackIndex)
        subtitleID = Int(player.currentVideoSubTitleIndex)
        if parts.isEmpty { readChapters() }
    }

    private func readChapters() {
        func seconds(_ value: Any?) -> Double? { (value as? NSNumber).map { $0.doubleValue / 1000 } }
        let all = player.chapterDescriptions(ofTitle: max(player.currentTitleIndex, 0)).compactMap { $0 as? [AnyHashable: Any] }
        var chapters: [Chapter] = []
        for (i, c) in all.enumerated() {
            guard let start = seconds(c[VLCChapterDescriptionTimeOffset]) else { continue }
            // The length is sometimes missing. Then the chapter lasts until the next one.
            var end = start + (seconds(c[VLCChapterDescriptionDuration]) ?? 0)
            if end <= start { end = i + 1 < all.count ? seconds(all[i + 1][VLCChapterDescriptionTimeOffset]) ?? duration : duration }
            chapters.append(Chapter(name: c[VLCChapterDescriptionName] as? String ?? "", start: start, end: end))
        }
        parts = Chapter.parts(chapters, duration: duration)
        if UserDefaults.standard.string(forKey: "demo") != nil { print("CHAPTERS title \(player.currentTitleIndex) raw \(all.count) duration \(duration) read \(chapters.count) parts \(parts.map { "\($0.part) \($0.chapter.start)-\($0.chapter.end)" })") }
    }

    func mediaPlayerStateChanged(_ aNotification: Notification) {
        let state = player.state
        DispatchQueue.main.async { [self] in
            switch state {
            case .playing: if wantsPlay { phase = .playing } else if !closed { player.pause() }
            case .paused: if !wantsPlay { phase = .paused }
            case .ended:
                // Far from the end it is the connection that broke, not the film that is over.
                let broken = duration > 0 && duration - time > 60
                if !broken { phase = .ended } else if Date().timeIntervalSince(lastReopen) > 20 { reopen() } else { phase = .failed }
            case .error: phase = .failed
            case .esAdded: if !restoring { readTracks() }
            default: break
            }
        }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        let now = Double(player.time.intValue) / 1000
        let length = Double(player.media?.length.intValue ?? 0) / 1000
        DispatchQueue.main.async { [self] in
            guard !closed else { return }
            lastTick = Date()
            if length > 0 { duration = length }
            if let start = startAt, duration > 0 {
                startAt = nil
                seek(start)
                if restoring { restore() } else { readTracks() }
                return
            }
            // Just after a jump VLC still reports the old place for a moment.
            if let s = soughtTo {
                if Date().timeIntervalSince(s.at) < 1.5, abs(now - s.goal) > 4 { return }
                soughtTo = nil
            }
            time = now
            if let at = sleepAt, at <= Date() { sleepAt = nil; pause() }
            if restoring, startAt == nil { restore() }
            if wantsPlay, phase == .loading || phase == .paused { phase = .playing }
        }
    }
}

private struct VLCSurface: UIViewRepresentable {
    let model: VLCModel
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        model.player.drawable = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
}

private struct VLCPlayerScreen: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var scene
    @StateObject private var model: VLCModel
    let stream: Stream
    let target: Target
    let full: Title
    let next: Target?
    let previous: Target?
    let finish: (PlayerResult) -> Void

    @State private var controls = true
    @State private var scrub: Double?
    @State private var panel: PlayerPanel?
    @State private var found: [Subtitle] = []
    @State private var hide: Task<Void, Never>?
    @State private var saved = 0.0
    @State private var ended = false
    @State private var speed = 1.0
    @State private var prepared = false
    @State private var locked = false
    @State private var boosting = false
    /// Where the film was when the card for the next episode appeared.
    @State private var cardFrom: Double?
    /// The person wants to see the credits.
    @State private var staying = false
    @State private var skipped: Set<Double> = []

    init(stream: Stream, target: Target, full: Title, next: Target?, previous: Target?, subtitleSize: Int, lift: Int, finish: @escaping (PlayerResult) -> Void) {
        let screen = UIScreen.main.nativeBounds.size
        _model = StateObject(wrappedValue: VLCModel(subtitleSize: subtitleSize, lift: lift, screen: Double(min(screen.width, screen.height))))
        self.stream = stream
        self.target = target
        self.full = full
        self.next = next
        self.previous = previous
        self.finish = finish
    }
    private var skip: Double { Double(app.preferences.skip) }

    private var credits: Double? { model.parts.first { $0.part == .credits }?.chapter.start }
    private var nearEnd: Bool { next != nil && NextUp.shows(model.time, model.duration, credits) }
    private var goesOn: Bool { app.preferences.autoNext && !model.sleepAtEnd && !staying }
    /// The intro or recap that is playing now. Films are left alone, their chapters are scenes.
    private var opening: (part: Chapter.Part, chapter: Chapter)? {
        guard target.episode != nil || !target.isCatalog else { return nil }
        return model.parts.first { $0.part != .credits && model.time >= $0.chapter.start && model.time < $0.chapter.end - 2 }
    }

    /// Runs on every tick: skips the intro when asked to, and goes on to the next episode.
    private func follow(_ now: Double) {
        if app.preferences.skipIntro, model.phase == .playing, let opening, skipped.insert(opening.chapter.start).inserted { model.seek(opening.chapter.end) }
        guard nearEnd else { if cardFrom != nil { cardFrom = nil }; return }
        guard let from = cardFrom else { cardFrom = now; return }
        if goesOn, model.wantsPlay, scrub == nil, panel == nil, now >= NextUp.leaves(from, model.duration, credits) { leave(.next) }
    }

    private func nextCard(_ next: Target) -> some View {
        let from = cardFrom ?? model.time, end = NextUp.leaves(from, model.duration, credits)
        let left = max(0, Int((end - model.time).rounded(.up)))
        return HStack(spacing: 14) {
            Color.clear.frame(width: 128, height: 72)
                .background { ZStack { Theme.panel; Picture(address: next.episode?.thumbnail ?? next.title.background, pixels: 400) } }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(goesOn ? "Next episode in \(left)" : "Next episode").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Color.white.opacity(0.75))
                Text(next.label).font(.subheadline.weight(.bold)).lineLimit(1)
                HStack(spacing: 8) {
                    Button { leave(.next) } label: { Label("Play now", systemImage: "play.fill").font(.footnote.weight(.bold)).padding(.horizontal, 14).frame(minHeight: 36).foregroundStyle(Theme.on).background(Theme.fill, in: Capsule()) }
                    if goesOn { Button { withAnimation(.easeOut(duration: 0.2)) { staying = true } } label: { Text("Watch credits").font(.footnote.weight(.semibold)).padding(.horizontal, 12).frame(minHeight: 36).background(Color.white.opacity(0.16), in: Capsule()) } }
                }
                .buttonStyle(Press())
            }
        }
        .padding(10)
        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 18, style: .continuous)).hairline(18)
        .frame(maxWidth: 420)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VLCSurface(model: model).ignoresSafeArea()
            gestures
            if model.phase == .loading || model.stalled { ProgressView().controlSize(.large).tint(.white) }
            if controls { Group { if locked { unlock } else { overlay } }.transition(.opacity) }
            if boosting {
                Label("2×", systemImage: "forward.fill").font(.headline).padding(.horizontal, 16).frame(minHeight: 40).liquidGlass(in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding(.top, 24).allowsHitTesting(false)
            }
            if nearEnd, !locked {
                Group { if let next { nextCard(next) } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 24).padding(.bottom, controls ? 160 : 28)
            } else if let opening, !locked {
                Button { model.seek(opening.chapter.end); showControls() } label: {
                    Label(opening.part == .recap ? "Skip recap" : "Skip intro", systemImage: "forward.fill").font(.headline).padding(.horizontal, 20).frame(minHeight: 48).foregroundStyle(Theme.on).background(Theme.fill, in: Capsule())
                }
                .buttonStyle(Press())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 24).padding(.bottom, controls ? 160 : 28)
            }
        }
        .foregroundStyle(.white)
        .onAppear {
            speed = app.preferences.speed
            model.open(stream, at: app.preferences.resume ? app.library.resumePoint(target) : nil)
            showControls()
        }
        .task { found = await app.subtitles(target) }
        .task(id: model.phase == .playing) { if model.phase == .playing { await prepare() } }
        .onChange(of: model.phase) { phase in
            switch phase {
            case .playing:
                showControls()
                app.scrobble(.start, target, position: model.time, duration: model.duration)
            case .paused: save(); app.scrobble(.pause, target, position: model.time, duration: model.duration)
            case .ended: leave(goesOn && next != nil ? .next : .closed)
            case .failed: leave(.failed("The file could not be played. Try another source."))
            case .loading: break
            }
        }
        .onChange(of: app.preferences.subtitleLift) { model.moveSubtitles($0) }
        .onChange(of: model.time) { now in
            if abs(now - saved) > 15 { save() }
            follow(now)
        }
        .onChange(of: scene) { phase in if phase == .background { save(); if model.wantsPlay { model.pause() } } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            // A call or an alarm pauses the film.
            if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue, model.wantsPlay { model.pause() }
        }
        .sheet(item: $panel, onDismiss: { showControls() }) { TrackSheet(model: model, panel: $0, found: found, speed: $speed) }
    }

    /// Once the picture is running: chosen speed, sound and subtitles.
    private func prepare() async {
        guard !prepared else { return }
        if speed != 1 { model.setSpeed(speed) }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        guard !Task.isCancelled else { return }
        prepared = true
        model.readTracks()
        let p = app.preferences
        if !p.audioLanguage.isEmpty, let t = model.audio.first(where: { Language.matches($0.name, p.audioLanguage) }) { model.pickAudio(t.id) }
        guard p.autoSubtitles else { return }
        if let t = model.subtitles.first(where: { Language.matches($0.name, p.subtitleLanguage) }) { return model.pickSubtitle(t.id) }
        for _ in 0..<10 where found.isEmpty { try? await Task.sleep(nanoseconds: 500_000_000) }
        if let s = found.first(where: { $0.lang == p.subtitleLanguage }) {
            do { try await model.fetch(s) } catch { app.packages.add(log: "warn", "Subtitles: \(error.localizedDescription)") }
        }
    }

    private func save() {
        saved = model.time
        app.report(target, position: model.time, duration: model.duration, full: full)
    }

    private func leave(_ result: PlayerResult) {
        guard !ended else { return }
        ended = true
        hide?.cancel()
        if model.phase == .ended { model.time = model.duration }
        if case .next = result { model.time = max(model.time, model.duration * 0.95) }
        if case .failed = result {} else {
            app.scrobble(.stop, target, position: model.time, duration: model.duration)
            save()
        }
        model.close()
        finish(result)
    }

    private func showControls() {
        withAnimation(.easeOut(duration: 0.15)) { controls = true }
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, scrub == nil, panel == nil, model.phase == .playing else { return }
            withAnimation(.easeOut(duration: 0.3)) { controls = false }
        }
    }

    private var gestures: some View {
        HStack(spacing: 0) {
            ForEach([-skip, skip], id: \.self) { step in
                Color.clear.contentShape(Rectangle())
                    .onTapGesture(count: 2) { if locked { showControls() } else { model.seek(model.time + step); showControls() } }
                    .onTapGesture { if controls { withAnimation(.easeOut(duration: 0.2)) { controls = false } } else { showControls() } }
                    .onLongPressGesture(minimumDuration: 0.4) {
                        guard !locked, model.phase == .playing else { return }
                        boosting = true
                        model.setSpeed(max(speed, 1) * 2)
                        withAnimation(.easeOut(duration: 0.2)) { controls = false }
                    } onPressingChanged: { down in
                        if !down, boosting { boosting = false; model.setSpeed(speed) }
                    }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// The only thing on screen while it is locked, so that a hand or a child cannot stop the film.
    private var unlock: some View {
        Button { locked = false; showControls() } label: {
            Label("Unlock", systemImage: "lock.fill").font(.headline).padding(.horizontal, 22).frame(minHeight: 52).liquidGlass(in: Capsule())
        }
        .buttonStyle(Press(depth: 0.88))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 36)
    }

    private var overlay: some View {
        ZStack {
            VStack {
                LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .top, endPoint: .bottom).frame(height: 150)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom).frame(height: 230)
            }
            .ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    button("chevron.left", "Close") { leave(.closed) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(target.episode == nil ? target.title.name : "\(target.title.name) · \(target.label)").font(.headline).lineLimit(1)
                        Text(stream.name).font(.caption).opacity(0.7).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 12)
                    button("lock.open.fill", "Lock the screen") { locked = true; showControls() }
                    button("captions.bubble.fill", "Choose subtitles") { open(.subtitles) }
                    button("music.note", "Choose audio track") { open(.audio) }
                    button("gearshape.fill", "Speed and sleep timer") { open(.settings) }
                    CornerLogo()
                }
                Spacer()
                VStack(spacing: 8) {
                    HStack(spacing: 16) {
                        Text(clock(scrub ?? model.time)).frame(minWidth: 52, alignment: .leading)
                        Timeline(time: scrub ?? model.time, duration: model.duration, step: skip) { goal, done in
                            if done { model.seek(goal); scrub = nil; showControls() } else { scrub = goal }
                        }
                        Text(clock(model.duration)).frame(minWidth: 52, alignment: .trailing)
                    }
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    HStack(spacing: 0) {
                        control("backward.end.fill", "Previous episode", previous != nil) { leave(.previous) }
                        control("gobackward.\(app.preferences.skip)", "Back \(app.preferences.skip) seconds") { model.seek(model.time - skip); showControls() }
                        Button { model.toggle(); showControls() } label: {
                            Image(systemName: model.wantsPlay ? "pause.fill" : "play.fill").font(.title2.weight(.bold)).foregroundStyle(Theme.on).swapSymbol()
                                .frame(maxWidth: .infinity, minHeight: 58)
                                .background { RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.fill).frame(maxWidth: 220) }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(Press(depth: 0.88)).accessibilityLabel(model.wantsPlay ? "Pause" : "Play")
                        control("goforward.\(app.preferences.skip)", "Forward \(app.preferences.skip) seconds") { model.seek(model.time + skip); showControls() }
                        control("forward.end.fill", "Next episode", next != nil) { leave(.next) }
                    }
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 16)
        }
    }

    private func open(_ choice: PlayerPanel) {
        model.readTracks()
        panel = choice
    }

    private func control(_ icon: String, _ label: String, _ on: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.title2.weight(.semibold)).foregroundStyle(on ? Theme.accent : Color.white.opacity(0.35)).frame(maxWidth: .infinity, minHeight: 58).contentShape(Rectangle())
        }
        .buttonStyle(Press(depth: 0.88)).disabled(!on).accessibilityLabel(label)
    }

    private func button(_ icon: String, _ label: String, _ size: CGFloat = 24, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: size, weight: .semibold)).foregroundStyle(Theme.accent).frame(width: size + 32, height: size + 32).contentShape(Rectangle()) }.buttonStyle(Press(depth: 0.88)).accessibilityLabel(label)
    }

    private func clock(_ seconds: Double) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// A thin line across the whole picture. The touch area is taller than what is drawn.
private struct Timeline: View {
    let time: Double
    let duration: Double
    let step: Double
    let move: (_ goal: Double, _ done: Bool) -> Void
    @State private var dragging = false

    var body: some View {
        GeometryReader { g in
            let part: CGFloat = duration > 0 ? CGFloat(min(max(time / duration, 0), 1)) : 0
            let knob: CGFloat = dragging ? 24 : 14, line: CGFloat = dragging ? 7 : 4
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.3)).frame(height: line)
                Capsule().fill(Theme.accent).frame(width: g.size.width * part, height: line)
                Circle().fill(Theme.accent).frame(width: knob, height: knob).offset(x: (g.size.width - knob) * part)
            }
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: dragging)
            .frame(width: g.size.width, height: g.size.height, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in guard duration > 0 else { return }; dragging = true; move(goal(v.location.x, g.size.width), false) }
                .onEnded { v in dragging = false; if duration > 0 { move(goal(v.location.x, g.size.width), true) } })
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue("\(Int(time) / 60) of \(Int(duration) / 60) minutes")
        .accessibilityAdjustableAction { way in
            switch way {
            case .increment: move(min(time + step, duration), true)
            case .decrement: move(max(time - step, 0), true)
            @unknown default: break
            }
        }
    }
    private func goal(_ x: CGFloat, _ width: CGFloat) -> Double { min(max(Double(x / max(width, 1)), 0), 1) * duration }
}

private enum PlayerPanel: String, Identifiable {
    case subtitles, audio, settings
    var id: String { rawValue }
    var name: String { ["subtitles": "Subtitles", "audio": "Language", "settings": "Settings"][rawValue]! }
}

private struct TrackSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var app: AppModel
    @ObservedObject var model: VLCModel
    let panel: PlayerPanel
    let found: [Subtitle]
    @Binding var speed: Double
    @State private var loading: String?
    @State private var error: String?
    @State private var shift = 0.0

    var body: some View {
        NavigationStack {
            List {
                switch panel {
                case .audio:
                    if model.audio.isEmpty { Text("The audio tracks are not loaded yet. Wait until playback starts and open this again.").foregroundStyle(Theme.dim) }
                    if model.audio.count == 1 { Text("This file has only one language.").foregroundStyle(Theme.dim) }
                    Rows { ForEach(model.audio) { t in row(t.name, model.audioID == t.id) { model.pickAudio(t.id) } } }
                case .settings:
                    Rows("Speed") {
                        ForEach(PlaybackSpeed.all, id: \.self) { s in row(PlaybackSpeed.label(s), speed == s) { speed = s } }
                    }
                    Rows {
                        row("Off", model.sleepAt == nil && !model.sleepAtEnd) { sleep(nil, false) }
                        ForEach([15, 30, 45, 60], id: \.self) { m in row("In \(m) minutes", false) { sleep(m, false) } }
                        row("When this ends", model.sleepAtEnd) { sleep(nil, true) }
                    } header: { Text("Sleep timer") } footer: { if let at = model.sleepAt { Text("Pauses at \(at.formatted(date: .omitted, time: .shortened)).") } }
                case .subtitles:
                    Rows("In the file") {
                        row("Off", model.subtitleID < 0) { model.pickSubtitle(-1) }
                        ForEach(model.subtitles) { t in row(t.name, model.subtitleID == t.id) { model.pickSubtitle(t.id) } }
                    }
                    Rows {
                        ForEach(SubtitlePlace.all, id: \.lift) { p in
                            row(p.name, model.lift == p.lift) { app.preferences.subtitleLift = p.lift; dismiss() }
                        }
                    } header: { Text("Position") } footer: { Text("The film loads again for a moment and continues where you were.") }
                    Rows("Sync") {
                        Stepper(String(format: "Delay %+.1f s", shift), onIncrement: { change(0.5) }, onDecrement: { change(-0.5) })
                    }
                    Rows("Download") {
                        if let error { Text(error).foregroundStyle(Theme.accent) }
                        if found.isEmpty { Text("None found").foregroundStyle(Theme.dim) }
                        ForEach(found.prefix(80)) { s in
                            Button { download(s) } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(Locale(identifier: "en").localizedString(forLanguageCode: s.lang)?.capitalized ?? s.lang)
                                        Text(s.name).font(.caption).foregroundStyle(Theme.dim).lineLimit(1)
                                    }
                                    Spacer()
                                    if loading == s.id { ProgressView() }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle(panel.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .onAppear { shift = model.subtitleShift }
        .onChange(of: speed) { model.setSpeed($0) }
    }

    private func sleep(_ minutes: Int?, _ atEnd: Bool) {
        model.sleepAt = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
        model.sleepAtEnd = atEnd
    }

    private func change(_ by: Double) { model.shiftSubtitles(by); shift += by }

    private func row(_ name: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { HStack { Text(name); Spacer(); if on { Image(systemName: "checkmark").foregroundStyle(Theme.accent) } } }.buttonStyle(.plain)
    }

    private func download(_ s: Subtitle) {
        loading = s.id
        error = nil
        Task {
            do { try await model.fetch(s); dismiss() } catch { self.error = error.localizedDescription }
            loading = nil
        }
    }
}

enum PlaybackSpeed {
    static let all = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    static func label(_ s: Double) -> String { s == 1 ? "Normal" : String(format: "%gx", s) }
}

/// Apple's player: only MP4 and HLS, but with AirPlay and picture in picture.
private struct NativePlayerScreen: View {
    @EnvironmentObject private var app: AppModel
    let stream: Stream
    let target: Target
    let full: Title
    let finish: (PlayerResult) -> Void
    @State private var player = AVPlayer()
    private let tick = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        AVController(player: player).ignoresSafeArea().background(Color.black)
            .overlay(alignment: .topLeading) {
                Button { close(.closed) } label: { Image(systemName: "xmark").font(.headline).foregroundStyle(.white).frame(width: 48, height: 48).background(.black.opacity(0.5), in: Circle()) }
                    .padding(.top, 60).padding(.leading, 16).accessibilityLabel("Close")
            }
            .onAppear {
                guard let url = Web.url(stream.url) else { return close(.failed("Invalid address")) }
                let options = stream.headers.map { ["AVURLAssetHTTPHeaderFieldsKey": $0 as Any] }
                player.replaceCurrentItem(with: AVPlayerItem(asset: AVURLAsset(url: url, options: options)))
                if let start = app.library.resumePoint(target) { player.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }
                player.play()
            }
            .onReceive(tick) { _ in
                if player.currentItem?.status == .failed { close(.failed("Apple's player can't handle this file. Use the normal Play.")) } else { save() }
            }
    }
    private func save() {
        guard let d = player.currentItem?.duration.seconds, d.isFinite else { return }
        app.report(target, position: player.currentTime().seconds, duration: d, full: full)
    }
    private func close(_ result: PlayerResult) {
        save()
        if let d = player.currentItem?.duration.seconds, d.isFinite { app.scrobble(.stop, target, position: player.currentTime().seconds, duration: d) }
        player.pause()
        finish(result)
    }
}

private struct AVController: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let c = AVPlayerViewController()
        c.player = player
        c.allowsPictureInPicturePlayback = true
        return c
    }
    func updateUIViewController(_ c: AVPlayerViewController, context: Context) {}
}
