import SwiftUI

/// Faces on a title's page. A tap shows what else the person has done.
struct PeopleRow: View {
    @Environment(\.horizontalSizeClass) private var width
    let people: [Person]
    var body: some View {
        let size: CGFloat = width == .regular ? 104 : 84
        VStack(alignment: .leading, spacing: 10) {
            Text("Cast and crew").font(Theme.display(22)).foregroundStyle(Theme.paper).pageSides()
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(people) { p in
                        NavigationLink { PersonView(person: p) } label: {
                            VStack(spacing: 6) {
                                Face(photo: p.photo, size: size)
                                Text(p.name).font(.footnote.weight(.semibold)).foregroundStyle(Theme.paper).lineLimit(2, reservesSpace: true)
                                Text(p.role ?? " ").font(.caption).foregroundStyle(Theme.dim).lineLimit(1)
                            }
                            .multilineTextAlignment(.center).frame(width: size + 10)
                        }
                        .buttonStyle(Press()).accessibilityElement(children: .combine)
                    }
                }
                .pageSides()
            }
            .frame(height: size + 66)
        }
    }
}

private struct Face: View {
    let photo: String?
    let size: CGFloat
    var body: some View {
        ZStack {
            Theme.panel
            Image(systemName: "person.fill").font(.system(size: size * 0.36)).foregroundStyle(Theme.dim)
            // Faces are near the top of the picture.
            Color.clear.overlay(alignment: .top) { Picture(address: photo, pixels: Int(size * 3)) }
        }
        .frame(width: size, height: size).clipShape(Circle())
        .overlay { Circle().strokeBorder(Color.white.opacity(0.1), lineWidth: 1) }
    }
}

struct PersonView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.horizontalSizeClass) private var width
    let person: Person
    @State var page: PersonPage?
    @State private var error: String?
    @State private var whole = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: width == .regular ? 28 : 18) {
                    Face(photo: page?.photo ?? person.photo, size: width == .regular ? 170 : 110)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(person.name).font(Theme.display(width == .regular ? 44 : 30)).foregroundStyle(Theme.paper)
                        ForEach(page?.facts ?? [], id: \.0) { fact in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(fact.0).foregroundStyle(Theme.dim).frame(width: 44, alignment: .leading)
                                Text(fact.1).foregroundStyle(Theme.paper)
                            }
                            .font(.subheadline)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .pageSides()
                if let about = page?.about {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(about).font(.subheadline).foregroundStyle(Theme.paper.opacity(0.88)).lineLimit(whole ? nil : 4)
                        Button(whole ? "Show less" : "Read more") { withAnimation(.easeOut(duration: 0.2)) { whole.toggle() } }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }
                    .frame(maxWidth: 760, alignment: .leading).pageSides()
                }
                if let titles = page?.titles, !titles.isEmpty {
                    Text("Known for").font(Theme.display(22)).foregroundStyle(Theme.paper).pageSides()
                    PosterGrid(titles: titles) {}
                }
                if let error { Message(icon: "wifi.slash", heading: "Could not load", text: error, button: "Try again") { Task { await load() } } }
                else if page == nil { ProgressView().frame(maxWidth: .infinity).padding(40) }
            }
            .padding(.top, width == .regular ? 72 : 12).padding(.bottom, 32)
        }
        .movesDock()
        .background(Theme.ink)
        .navigationTitle(width == .regular ? "" : person.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { if page == nil { await load() } }
    }

    private func load() async {
        error = nil
        do { page = try await app.page(person) } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}
