import LocalAuthentication
import SwiftUI

/// Four digits in front of a profile: to open it, or to choose a new code.
struct PinView: View {
    enum Purpose { case open, choose }
    @EnvironmentObject private var app: AppModel
    @Environment(\.accessibilityReduceMotion) private var still
    let profile: Profile
    let purpose: Purpose
    /// true when the code was right or a new one has been saved.
    let done: (Bool) -> Void
    @State private var typed = ""
    @State private var first: String?
    @State private var message = ""
    @State private var shake: CGFloat = 0
    @State private var waitUntil: Date?

    private var heading: String {
        if purpose == .open { return "Enter PIN" }
        return first == nil ? "Choose a PIN" : "Enter it again"
    }

    var body: some View {
        GeometryReader { g in
            // A lying iPhone is low: the keys stand beside the picture instead of under it.
            let low = g.size.height < 560
            ZStack {
                Theme.ink.ignoresSafeArea()
                if low { HStack(spacing: 56) { top; keys(56) } } else { VStack(spacing: 34) { top; keys(76) } }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .background(Theme.ink)
        .onAppear { waitUntil = app.pinWait }
        .task(id: waitUntil) {
            guard let end = waitUntil else { return }
            while end > Date() {
                message = "Too many tries. Wait \(Int(end.timeIntervalSinceNow.rounded(.up))) seconds."
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled { return }
            }
            waitUntil = nil
            message = ""
        }
    }

    private var top: some View {
        VStack(spacing: 16) {
            ProfileMark(profile: profile, size: 88)
            Text(profile.name).font(.title2.weight(.bold)).foregroundStyle(Theme.paper)
            Text(heading).font(.headline).foregroundStyle(Theme.dim)
            HStack(spacing: 18) {
                ForEach(0..<4, id: \.self) { i in
                    Circle().strokeBorder(Theme.paper.opacity(0.5), lineWidth: 1.5)
                        .background { if i < typed.count { Circle().fill(Theme.accent) } }
                        .frame(width: 16, height: 16)
                }
            }
            .offset(x: shake)
            .accessibilityElement(children: .ignore).accessibilityLabel("\(typed.count) of 4 digits")
            Text(message.isEmpty ? " " : message).font(.footnote).foregroundStyle(Theme.accent).multilineTextAlignment(.center)
        }
        .frame(maxWidth: 300)
    }

    private func keys(_ size: CGFloat) -> some View {
        VStack(spacing: 14) {
            ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]], id: \.self) { line in
                HStack(spacing: 22) { ForEach(line, id: \.self) { key($0, size) } }
            }
            HStack(spacing: 22) {
                Button { done(false) } label: { Text("Cancel").font(.subheadline.weight(.semibold)).frame(width: size, height: size).contentShape(Rectangle()) }.buttonStyle(Press())
                key("0", size)
                Button { if !typed.isEmpty { typed.removeLast() } } label: { Image(systemName: "delete.left").font(.title3).frame(width: size, height: size).contentShape(Rectangle()) }
                    .buttonStyle(Press()).accessibilityLabel("Delete")
            }
            if purpose == .open {
                Button("Forgot PIN?") { Task { await forgot() } }.font(.subheadline).foregroundStyle(Theme.dim).frame(minHeight: 44)
            }
        }
        .foregroundStyle(Theme.paper)
    }

    private func key(_ digit: String, _ size: CGFloat) -> some View {
        Button { press(digit) } label: { Text(digit).font(.title.weight(.medium)).frame(width: size, height: size).liquidGlass(in: Circle()) }
            .buttonStyle(Press(depth: 0.9)).disabled(waitUntil != nil)
    }

    private func press(_ digit: String) {
        guard typed.count < 4 else { return }
        Haptic.tap()
        if waitUntil == nil { message = "" }
        typed += digit
        guard typed.count == 4 else { return }
        let code = typed
        Task {
            // Long enough to see the last dot fill.
            try? await Task.sleep(nanoseconds: 140_000_000)
            check(code)
        }
    }

    private func check(_ code: String) {
        switch purpose {
        case .open:
            if app.tryPin(code, for: profile) { return done(true) }
            wrong("Wrong PIN")
            waitUntil = app.pinWait
        case .choose:
            guard let first else {
                first = code
                typed = ""
                return
            }
            if first == code {
                app.setPin(code, for: profile)
                done(true)
            } else {
                self.first = nil
                wrong("The codes were not the same. Start again.")
            }
        }
    }

    private func wrong(_ text: String) {
        typed = ""
        message = text
        guard !still else { return }
        Task {
            for x: CGFloat in [-12, 12, -8, 8, 0] {
                withAnimation(.linear(duration: 0.06)) { shake = x }
                try? await Task.sleep(nanoseconds: 60_000_000)
            }
        }
    }

    /// The owner of the device can always get in, with its own passcode.
    private func forgot() async {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            message = "Set a passcode on this device first, then you can remove the PIN with it."
            return
        }
        guard (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Remove the PIN for \(profile.name)")) == true else { return }
        app.setPin(nil, for: profile)
        done(true)
    }
}
