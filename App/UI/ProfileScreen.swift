import SwiftUI

struct ProfileMark: View {
    static let colors: [UInt32] = [0xE3263A, 0xFFFFFF, 0x7A1420, 0x8C8C8C, 0x3A3A3A, 0xD0D0D0]
    /// The light ones carry black letters.
    static func ink(_ color: Int) -> Color { color % 2 == 1 ? Theme.ink : Theme.paper }
    let profile: Profile
    let size: CGFloat
    var body: some View {
        if let avatar = profile.avatar, Self.avatars.contains(where: { $0.id == avatar }) {
            Image("avatar-" + avatar).resizable().aspectRatio(contentMode: .fill).frame(width: size, height: size).clipShape(Circle())
        } else { letter }
    }
    static let avatars: [(id: String, name: String)] = [("fox", "Räv"), ("owl", "Uggla"), ("robot", "Robot"), ("ghost", "Spöke"), ("axolotl", "Axolotl"), ("astronaut", "Astronaut"),
                                                        ("panda", "Panda"), ("octopus", "Bläckfisk"), ("dragon", "Drake"), ("mushroom", "Svamp"), ("popcorn", "Popcorn"), ("bear", "Björn")]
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
    let done: () -> Void

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Theme.ink.ignoresSafeArea()
            Backdrop(address: backdrop?.background)
            LinearGradient(stops: [.init(color: Theme.ink, location: width == .regular ? 0.22 : 0), .init(color: Theme.ink.opacity(width == .regular ? 0.1 : 0.45), location: 1)], startPoint: .leading, endPoint: .trailing).ignoresSafeArea()
            if width == .regular, let backdrop {
                VStack(alignment: .trailing, spacing: 8) {
                    TitleArt(title: backdrop, size: 40).frame(maxWidth: 320, maxHeight: 130, alignment: .trailing)
                    Text(backdrop.genres.prefix(3).map { Catalog.swedish[$0] ?? $0 }.joined(separator: " · ")).font(.headline).foregroundStyle(Theme.paper)
                }
                .padding(36)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 12) {
                            Image("logo").resizable().aspectRatio(contentMode: .fit).frame(width: 46, height: 46).accessibilityHidden(true)
                            Text("Sync").font(.system(size: 46, weight: .heavy)).foregroundStyle(Theme.paper)
                        }
                        Text("Vem tittar?").font(.title3).foregroundStyle(Theme.paper)
                    }
                    ForEach(app.profiles) { p in
                        HStack(spacing: 12) {
                            Button { app.select(p); done() } label: {
                                HStack(spacing: 18) {
                                    ProfileMark(profile: p, size: 84).clipShape(Circle())
                                        .overlay { Circle().strokeBorder(Theme.paper.opacity(p.id == app.profile.id ? 1 : 0), lineWidth: 3) }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(p.name).font(.title2.weight(.bold)).foregroundStyle(Theme.paper).lineLimit(1)
                                        if p.id == app.profile.id { Text("Tittar nu").font(.subheadline).foregroundStyle(Theme.dim) }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Button { editing = p } label: { Image(systemName: "pencil").font(.headline).foregroundStyle(Theme.paper).frame(width: 46, height: 46).liquidGlass(in: Circle()) }
                                .buttonStyle(.plain).accessibilityLabel("Ändra \(p.name)")
                        }
                    }
                    Button { editing = Profile(id: UUID().uuidString, name: "", color: app.profiles.count) } label: {
                        HStack(spacing: 18) {
                            Image(systemName: "plus").font(.title.weight(.semibold)).frame(width: 84, height: 84).liquidGlass(in: Circle())
                            Text("Ny profil").font(.title3.weight(.semibold))
                        }
                        .foregroundStyle(Theme.paper)
                    }
                    .buttonStyle(.plain)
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
    }
}

private struct ProfileEditor: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var profile: Profile
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack { Spacer(); ProfileMark(profile: profile, size: 120); Spacer() }.listRowBackground(Color.clear)
                }
                Section("Namn") { TextField("Namn", text: $profile.name) }
                Section("Bild") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 12)], spacing: 12) {
                        ForEach(ProfileMark.avatars, id: \.id) { a in
                            pick(on: profile.avatar == a.id, label: a.name) { profile.avatar = a.id } content: {
                                Image("avatar-" + a.id).resizable().aspectRatio(contentMode: .fill)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                Section("Eller din bokstav") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 12)], spacing: 12) {
                        ForEach(ProfileMark.colors.indices, id: \.self) { i in
                            pick(on: profile.avatar == nil && profile.color % ProfileMark.colors.count == i, label: "Färg \(i + 1)") { profile.avatar = nil; profile.color = i } content: {
                                ProfileMark(profile: Profile(id: "", name: profile.name.isEmpty ? "?" : profile.name, color: i), size: 62)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                if profile.id != Profile.first.id && app.profiles.contains(where: { $0.id == profile.id }) {
                    Button("Ta bort profilen med lista och historik", role: .destructive) { app.remove(profile); dismiss() }
                }
            }
            .navigationTitle("Profil")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Spara") { app.save(profile); dismiss() }.disabled(profile.name.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
        }
    }

    private func pick<C: View>(on: Bool, label: String, action: @escaping () -> Void, @ViewBuilder content: () -> C) -> some View {
        Button(action: action) {
            content().frame(width: 62, height: 62).clipShape(Circle())
                .overlay { Circle().strokeBorder(on ? Theme.accent : Color.clear, lineWidth: 4) }
        }
        .buttonStyle(.plain).accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }
}
