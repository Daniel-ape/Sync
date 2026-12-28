import SwiftUI

/// The mark is two arrows that together make an S. Drawn on a 144 x 156 board.
private enum Board {
    static let size = CGSize(width: 144, height: 156)
    static func fit(_ path: Path, _ rect: CGRect) -> Path {
        let scale = min(rect.width / size.width, rect.height / size.height)
        return path.applying(CGAffineTransform(translationX: rect.midX - size.width / 2 * scale, y: rect.midY - size.height / 2 * scale).scaledBy(x: scale, y: scale))
    }
}
private struct ArrowLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 67, y: 78))
        p.addLine(to: CGPoint(x: 56, y: 78))
        p.addArc(center: CGPoint(x: 56, y: 55), radius: 23, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
        p.addLine(to: CGPoint(x: 96, y: 32))
        return Board.fit(p, rect)
    }
}
private struct ArrowHead: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 96, y: 12))
        p.addLine(to: CGPoint(x: 130, y: 32))
        p.addLine(to: CGPoint(x: 96, y: 52))
        p.closeSubpath()
        return Board.fit(p, rect)
    }
}

struct SyncMark: View {
    var height: CGFloat = 46
    /// How much of the arrows is drawn, from nothing to all of it.
    var drawn: CGFloat = 1
    var heads = true
    var body: some View {
        ZStack {
            arrow([.init(color: Color(hex: 0x7A2CF0), location: 0.12), .init(color: Color(hex: 0xC81F86), location: 0.5), .init(color: Color(hex: 0xFF3044), location: 0.88)])
            arrow([.init(color: Color(hex: 0xCDBDF2), location: 0.12), .init(color: Color(hex: 0xFFFFFF), location: 0.5)]).rotationEffect(.degrees(180))
        }
        .frame(width: height * Board.size.width / Board.size.height, height: height)
        .accessibilityHidden(true)
    }
    private func arrow(_ colors: [Gradient.Stop]) -> some View {
        let unit = height / Board.size.height
        let paint = LinearGradient(stops: colors, startPoint: .bottomLeading, endPoint: .topTrailing)
        return ZStack {
            ArrowLine().trim(from: 0, to: drawn).stroke(paint, style: StrokeStyle(lineWidth: 26 * unit))
            ZStack {
                ArrowHead().fill(paint)
                ArrowHead().stroke(paint, style: StrokeStyle(lineWidth: 9 * unit, lineJoin: .round))
            }
            .scaleEffect(heads ? 1 : 0.2, anchor: UnitPoint(x: 0.67, y: 0.2))
            .opacity(heads ? 1 : 0)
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

/// The arrows draw themselves from the middle, the heads snap on and the name slides out. A tap skips it.
struct StartAnimation: View {
    let done: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var drawn: CGFloat = 0
    @State private var heads = false
    @State private var name = false
    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()
            HStack(spacing: name ? 22 : 0) {
                SyncMark(height: 104, drawn: drawn, heads: heads)
                Text("Sync").font(.system(size: 84, weight: .heavy)).foregroundStyle(Theme.paper).fixedSize()
                    .frame(width: name ? nil : 0, alignment: .leading).clipped().opacity(name ? 1 : 0)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: done)
        .accessibilityElement(children: .ignore).accessibilityLabel("Sync startar")
        .task {
            if still {
                (drawn, heads, name) = (1, true, true)
                await wait(0.7)
            } else {
                await wait(0.1)
                withAnimation(.easeInOut(duration: 0.5)) { drawn = 1 }
                await wait(0.42)
                withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { heads = true }
                await wait(0.22)
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { name = true }
                await wait(0.75)
            }
            if !Task.isCancelled { done() }
        }
    }
    private func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
}
