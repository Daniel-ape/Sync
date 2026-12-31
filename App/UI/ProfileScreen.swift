import SwiftUI

struct ProfileMark: View {
    static let colors: [UInt32] = [0xE3263A, 0xFFFFFF, 0x7A1420, 0x8C8C8C, 0x3A3A3A, 0xD0D0D0]
    /// The light ones carry black letters.
    static func ink(_ color: Int) -> Color { color % 2 == 1 ? .black : Theme.paper }
    let profile: Profile
    let size: CGFloat
    var body: some View { picture.grayscale(Theme.palette.gray ? 1 : 0) }
    @ViewBuilder private var picture: some View {
        if let avatar = profile.avatar, Self.avatars.contains(where: { $0.id == avatar }) {
            Image("avatar-" + avatar).resizable().aspectRatio(contentMode: .fill).frame(width: size, height: size).clipShape(Circle())
        } else { letter }
    }
    static let avatars: [(id: String, name: String)] = [("fox", "Fox"), ("owl", "Owl"), ("robot", "Robot"), ("ghost", "Ghost"), ("axolotl", "Axolotl"), ("astronaut", "Astronaut"),
                                                        ("panda", "Panda"), ("octopus", "Octopus"), ("dragon", "Dragon"), ("mushroom", "Mushroom"), ("popcorn", "Popcorn"), ("bear", "Bear")]
    private var letter: some View {
        Text(profile.name.prefix(1).uppercased())
            .font(Theme.display(size * 0.55)).foregroundStyle(Self.ink(profile.color))
            .frame(width: size, height: size)
            .background(Color(hex: Self.colors[profile.color % Self.colors.count]), in: Circle())
    }
}

/// Who is watching? Profiles on the left, a popular title filling the screen behind them.
struct ProfileScreen: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.horizontalSizeClass) private var width
    @State private var editing: Profile?
    @State private var backdrop: Title?
    @State private var asking: Ask?
    /// What was asked for, once the code has been right.
    @State private var passed: Ask?
    private struct Ask: Identifiable {
        var profile: Profile
        var edit: Bool
        /// Whose code is asked for. A grown-up's when a kids profile is to be changed.
        var by: Profile
        var id: String { profile.id + "\(edit)" }
    }
    private func edit(_ p: Profile, new: Bool = false) {
        let children = p.isKids || (new && app.profiles.contains(where: \.isKids))
        if children, let guardian = app.guardian { asking = Ask(profile: p, edit: true, by: guardian) }
        else if app.isLocked(p) { asking = Ask(profile: p, edit: true, by: p) }
        else { editing = p }
    }
    let done: () -> Void

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Theme.ink.ignoresSafeArea()
            Backdrop(address: backdrop?.background)
            LinearGradient(stops: [.init(color: Theme.ink, location: width == .regular ? 0.22 : 0), .init(color: Theme.ink.opacity(width == .regular ? 0.1 : 0.45), location: 1)], startPoint: .leading, endPoint: .trailing).ignoresSafeArea()
            if width == .regular, let backdrop {
                VStack(alignment: .trailing, spacing: 8) {
                    TitleArt(title: backdrop, size: 40).frame(maxWidth: 320, maxHeight: 130, alignment: .trailing)
                    Text(backdrop.genres.prefix(3).map { $0 }.joined(separator: " · ")).font(.headline).foregroundStyle(Theme.paper)
                }
                .padding(36)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 4) {
                        SyncLogo(height: 52)
                        Text("Who's watching?").font(.title3).foregroundStyle(Theme.paper)
                    }
                    ForEach(app.profiles) { p in
                        HStack(spacing: 12) {
                            Button { if app.isLocked(p) { asking = Ask(profile: p, edit: false, by: p) } else { app.select(p); done() } } label: {
                                HStack(spacing: 18) {
                                    ProfileMark(profile: p, size: 84).clipShape(Circle())
                                        .overlay { Circle().strokeBorder(Theme.paper.opacity(p.id == app.profile.id ? 1 : 0), lineWidth: 3) }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(p.name).font(.title2.weight(.bold)).foregroundStyle(Theme.paper).lineLimit(1)
                                        if p.isKids { Text("Kids").font(.caption.weight(.bold)).foregroundStyle(Theme.on).padding(.horizontal, 9).padding(.vertical, 3).background(Theme.fill, in: Capsule()) }
                                        if p.id == app.profile.id { Text("Watching now").font(.subheadline).foregroundStyle(Theme.dim) }
                                    }
                                    Spacer(minLength: 0)
                                    if app.isLocked(p) { Image(systemName: "lock.fill").font(.subheadline).foregroundStyle(Theme.dim).accessibilityLabel("Has a PIN") }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(Press())
                            Button { edit(p) } label: { Image(systemName: "pencil").font(.headline).foregroundStyle(Theme.paper).frame(width: 46, height: 46).liquidGlass(in: Circle()) }
                                .buttonStyle(Press()).accessibilityLabel("Edit \(p.name)")
                        }
                    }
                    Button { edit(Profile(id: UUID().uuidString, name: "", color: app.profiles.count), new: true) } label: {
                        HStack(spacing: 18) {
                            Image(systemName: "plus").font(.title.weight(.semibold)).frame(width: 84, height: 84).liquidGlass(in: Circle())
                            Text("New profile").font(.title3.weight(.semibold))
                        }
                        .foregroundStyle(Theme.paper)
                    }
                    .buttonStyle(Press())
                }
                .frame(maxWidth: 380, alignment: .leading)
                .padding(.horizontal, width == .regular ? 48 : 24).padding(.vertical, 48)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task {
            guard backdrop == nil else { return }
            backdrop = (try? await app.catalog.list(.movie, .popular))?.prefix(20).filter { $0.background != nil }.randomElement()
        }
        .sheet(item: $editing) { ProfileEditor(profile: $0) }
        // The next step waits until the keys are gone. Two pages can't open and close at once.
        .fullScreenCover(item: $asking, onDismiss: {
            guard let ask = passed else { return }
            passed = nil
            if ask.edit { editing = ask.profile } else { app.select(ask.profile); done() }
        }) { ask in PinView(profile: ask.by, purpose: .open) { ok in passed = ok ? ask : nil; asking = nil } }
    }
}

private struct ProfileEditor: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var profile: Profile
    @State private var choosing = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack { Spacer(); ProfileMark(profile: profile, size: 120); Spacer() }.listRowBackground(Color.clear)
                }
                Rows("Name") { TextField("Name", text: $profile.name) }
                if profile.id != Profile.first.id {
                    Rows { Toggle("Kids profile", isOn: Binding(get: { profile.isKids }, set: { profile.kids = $0 ? true : nil })) }
                    footer: { Text(profile.isKids && app.guardian == nil
                                   ? "Shows only family titles, without Cloud and Settings. Set a PIN on your own profile too, otherwise children can switch to it."
                                   : "Shows only family titles, without Cloud and Settings. Goes by genre, not by age limit.") }
                }
                Rows("Picture") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 12)], spacing: 12) {
                        ForEach(ProfileMark.avatars, id: \.id) { a in
                            pick(on: profile.avatar == a.id, label: a.name) { profile.avatar = a.id } content: {
                                Image("avatar-" + a.id).resizable().aspectRatio(contentMode: .fill)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                Rows("Or your initial") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 12)], spacing: 12) {
                        ForEach(ProfileMark.colors.indices, id: \.self) { i in
                            pick(on: profile.avatar == nil && profile.color % ProfileMark.colors.count == i, label: "Color \(i + 1)") { profile.avatar = nil; profile.color = i } content: {
                                ProfileMark(profile: Profile(id: "", name: profile.name.isEmpty ? "?" : profile.name, color: i), size: 62)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                if app.profiles.contains(where: { $0.id == profile.id }) {
                    Rows {
                        Button(app.isLocked(profile) ? "Change PIN" : "Set a PIN") { choosing = true }
                        if app.isLocked(profile) { Button("Remove PIN", role: .destructive) { app.setPin(nil, for: profile) } }
                    } footer: { Text("Asked for when someone opens or edits this profile, and after five minutes away from the app.") }
                }
                if profile.id != Profile.first.id && app.profiles.contains(where: { $0.id == profile.id }) {
                    Button("Delete profile with its list and history", role: .destructive) { app.remove(profile); dismiss() }.listRowBackground(Theme.panel)
                }
            }
            .scrollContentBackground(.hidden).background(Theme.ink)
            .fullScreenCover(isPresented: $choosing) { PinView(profile: profile, purpose: .choose) { _ in choosing = false } }
            .navigationTitle("Profile")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { app.save(profile); dismiss() }.disabled(profile.name.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
        }
    }

    private func pick<C: View>(on: Bool, label: String, action: @escaping () -> Void, @ViewBuilder content: () -> C) -> some View {
        Button(action: action) {
            content().frame(width: 62, height: 62).clipShape(Circle())
                .overlay { Circle().strokeBorder(on ? Theme.accent : Color.clear, lineWidth: 4) }
        }
        .buttonStyle(Press()).accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }
}
