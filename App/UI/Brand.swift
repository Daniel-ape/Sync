import SwiftUI

/// The mark is two halves that together make an S, each with a dot at its end. Drawn on a 128 x 124 board.
private enum Board {
    static let size = CGSize(width: 128, height: 124)
    static func fit(_ path: Path, _ rect: CGRect) -> Path {
        let scale = min(rect.width / size.width, rect.height / size.height)
        return path.applying(CGAffineTransform(translationX: rect.midX - size.width / 2 * scale, y: rect.midY - size.height / 2 * scale).scaledBy(x: scale, y: scale))
    }
}
private struct HalfLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 59, y: 62))
        p.addLine(to: CGPoint(x: 48, y: 62))
        p.addArc(center: CGPoint(x: 48, y: 39), radius: 23, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
        p.addLine(to: CGPoint(x: 76, y: 16))
        return Board.fit(p, rect)
    }
}
/// The rounded end of the line, or the dot after it.
private struct Dot: Shape {
    let x: CGFloat
    func path(in rect: CGRect) -> Path { Board.fit(Path(ellipseIn: CGRect(x: x - 13, y: 3, width: 26, height: 26)), rect) }
}

struct SyncMark: View {
    var height: CGFloat = 46
    /// How much of the lines is drawn, from nothing to all of it.
    var drawn: CGFloat = 1
    var dots = true
    var body: some View {
        ZStack {
            half(Theme.palette.gray ? [.init(color: Color(hex: 0x4A4A4A), location: 0.12), .init(color: Color(hex: 0xA8A8A8), location: 0.88)]
                : [.init(color: Color(hex: 0x7A2CF0), location: 0.12), .init(color: Color(hex: 0xC81F86), location: 0.5), .init(color: Color(hex: 0xFF3044), location: 0.88)])
            half([.init(color: Color(hex: Theme.palette.gray ? 0xCCCCCC : 0xCDBDF2), location: 0.12), .init(color: Color(hex: 0xFFFFFF), location: 0.5)]).rotationEffect(.degrees(180))
        }
        .frame(width: height * Board.size.width / Board.size.height, height: height)
        .accessibilityHidden(true)
    }
    private func half(_ colors: [Gradient.Stop]) -> some View {
        let unit = height / Board.size.height
        let paint = LinearGradient(stops: colors, startPoint: .bottomLeading, endPoint: .topTrailing)
        return ZStack {
            HalfLine().trim(from: 0, to: drawn).stroke(paint, style: StrokeStyle(lineWidth: 26 * unit))
            Dot(x: 76).fill(paint).opacity(drawn == 1 ? 1 : 0)
            Dot(x: 112).fill(paint).scaleEffect(dots ? 1 : 0.1, anchor: UnitPoint(x: 0.875, y: 0.13)).opacity(dots ? 1 : 0)
        }
    }
}

/// Mark and name side by side.
struct SyncLogo: View {
    var height: CGFloat = 46
    var body: some View {
        HStack(spacing: height * 0.24) {
            SyncMark(height: height)
            Text("Sync").font(.system(size: height * 0.86, weight: .heavy)).foregroundStyle(Theme.paper).lineLimit(1).fixedSize()
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Sync")
    }
}

/// The corner of the player: the whole logo where there is room, otherwise the mark.
struct CornerLogo: View {
    @Environment(\.horizontalSizeClass) private var width
    var body: some View {
        Group { if width == .regular { SyncLogo(height: 32) } else { SyncMark(height: 30) } }
            .padding(.leading, 6).allowsHitTesting(false)
    }
}

/// The halves draw themselves from the middle, the dots snap on and the name slides out. A tap skips it.
struct StartAnimation: View {
    let done: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var drawn: CGFloat = 0
    @State private var dots = false
    @State private var name = false
    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()
            HStack(spacing: name ? 22 : 0) {
                SyncMark(height: 104, drawn: drawn, dots: dots)
                Text("Sync").font(.system(size: 84, weight: .heavy)).foregroundStyle(Theme.paper).fixedSize()
                    .frame(width: name ? nil : 0, alignment: .leading).clipped().opacity(name ? 1 : 0)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: done)
        .accessibilityElement(children: .ignore).accessibilityLabel("Sync is starting")
        .task {
            if still {
                (drawn, dots, name) = (1, true, true)
                await wait(0.7)
            } else {
                await wait(0.1)
                withAnimation(.easeInOut(duration: 0.5)) { drawn = 1 }
                await wait(0.42)
                withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { dots = true }
                await wait(0.22)
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { name = true }
                await wait(0.75)
            }
            if !Task.isCancelled { done() }
        }
    }
    private func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
}
