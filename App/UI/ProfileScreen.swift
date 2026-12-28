import SwiftUI

struct ProfileMark: View {
    static let colors: [UInt32] = [0xE3263A, 0xFFFFFF, 0x7A1420, 0x8C8C8C, 0x3A3A3A, 0xD0D0D0]
    /// The light ones carry black letters.
    static func ink(_ color: Int) -> Color { color % 2 == 1 ? Theme.ink : Theme.paper }
    let profile: Profile
    let size: CGFloat
    var body: some View {
        Text(profile.name.prefix(1).uppercased())
            .font(Theme.display(size * 0.55)).foregroundStyle(Self.ink(profile.color))
            .frame(width: size, height: size)
            .background(Color(hex: Self.colors[profile.color % Self.colors.count]), in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

struct ProfileScreen: View {
    @EnvironmentObject private var app: AppModel
    @State private var editing: Profile?
    let done: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text("Välj profil").font(Theme.display(40)).foregroundStyle(Theme.paper)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 20)], spacing: 28) {
                    ForEach(app.profiles) { p in
                        Button { app.select(p); done() } label: {
                            VStack(spacing: 10) {
                                ProfileMark(profile: p, size: 120)
                                Text(p.name).font(.headline).foregroundStyle(Theme.paper).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu { Button { editing = p } label: { Label("Ändra", systemImage: "pencil") } }
                    }
                }
                Button("Ny profil") { editing = Profile(id: UUID().uuidString, name: "", color: app.profiles.count) }.buttonStyle(MainButton(filled: false))
                Text("Varje profil har egen lista, historik och Trakt. Håll in en profil för att ändra den.").font(.footnote).foregroundStyle(Theme.dim)
            }
            .padding(24).padding(.top, 40)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.ink)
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
                TextField("Namn", text: $profile.name)
                HStack {
                    ForEach(ProfileMark.colors.indices, id: \.self) { i in
                        Button { profile.color = i } label: {
                            Circle().fill(Color(hex: ProfileMark.colors[i])).frame(width: 34, height: 34)
                                .overlay { if profile.color % ProfileMark.colors.count == i { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(ProfileMark.ink(i)) } }
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.plain).accessibilityLabel("Färg \(i + 1)")
                    }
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
}
