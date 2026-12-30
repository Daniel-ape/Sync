import SwiftUI

/// One feel for everything that can be pressed: it gives way a little and springs back.
struct Press: ButtonStyle {
    var depth: CGFloat = 0.955
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !still ? depth : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

/// Content fades in and rises a few points when it first shows, one piece after the other.
private struct Rise: ViewModifier {
    let order: Int
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || still ? 0 : 18)
            .onAppear {
                guard !shown else { return }
                withAnimation(.spring(response: 0.5, dampingFraction: 0.86).delay(Double(min(order, 8)) * 0.05)) { shown = true }
            }
    }
}

/// The picture grows very slowly, so that a still image feels alive.
private struct SlowZoom: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var near = false
    func body(content: Content) -> some View {
        content.scaleEffect(near ? 1.08 : 1)
            .onAppear { if !still { withAnimation(.linear(duration: 12)) { near = true } } }
    }
}

/// Pulling the page down stretches the picture at the top instead of showing a black gap.
private struct Stretchy: ViewModifier {
    let height: CGFloat
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.visualEffect { view, place in
                let pulled = max(place.frame(in: .scrollView).minY, 0)
                return view.scaleEffect(1 + pulled / height, anchor: .bottom)
            }
        } else { content }
    }
}

/// Posters settle into place as they slide in from the side.
private struct EdgeSettle: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *), !still {
            content.scrollTransition(.interactive, axis: .horizontal) { view, phase in
                view.scaleEffect(phase.isIdentity ? 1 : 0.92).opacity(phase.isIdentity ? 1 : 0.55)
            }
        } else { content }
    }
}

/// One icon turns into the other, as from play to pause.
private struct SwapSymbol: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) { content.contentTransition(.symbolEffect(.replace)) } else { content }
    }
}

extension View {
    func rise(_ order: Int = 0) -> some View { modifier(Rise(order: order)) }
    func slowZoom() -> some View { modifier(SlowZoom()) }
    func stretchy(_ height: CGFloat) -> some View { modifier(Stretchy(height: height)) }
    func edgeSettle() -> some View { modifier(EdgeSettle()) }
    func swapSymbol() -> some View { modifier(SwapSymbol()) }
    /// A hairline that lifts pictures off the black background.
    func hairline(_ radius: CGFloat) -> some View {
        overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1).allowsHitTesting(false) }
    }
}

@MainActor
enum Haptic {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
}

/// The shape of Home while it loads.
struct HomeSkeleton: View {
    @Environment(\.horizontalSizeClass) private var width
    @EnvironmentObject private var app: AppModel
    @State private var bright = false
    var body: some View {
        let wide = width == .regular, size = PosterSize.row(app.preferences, wide: wide), tall = PosterSize.height(app.preferences, size)
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 12) {
                block(wide ? 300 : 210, wide ? 54 : 40, 10)
                block(180, 14, 7)
                block(wide ? 400 : 280, 14, 7)
            }
            .padding(.top, wide ? 300 : 210).pageSides()
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 12) {
                    block(170, 20, 8).pageSides()
                    HStack(spacing: 12) { ForEach(0..<10, id: \.self) { _ in block(size, tall, 12) } }
                        .fixedSize().pageSides()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).clipped()
        .opacity(bright ? 1 : 0.45)
        .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { bright = true } }
        .accessibilityElement(children: .ignore).accessibilityLabel("Loading…")
    }
    private func block(_ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: r, style: .continuous).fill(Color(hex: 0x1E1E1E)).frame(width: w, height: h)
    }
}
