import SwiftUI

struct PaceBar: View {
    let ratio: Double
    let overshoot: Double
    var dueRatio: Double = 0
    let isOver: Bool
    let pace: Double?
    var height: CGFloat = DS.Size.bar

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let tick: CGFloat = 3
    static let gap: CGFloat = 2
    static let tickRise: CGFloat = 4
    static let outline: CGFloat = 2

    static func tickCenter(pace: Double, width: CGFloat) -> CGFloat {
        min(max(pace * width, tick / 2), width - tick / 2)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let center = isOver ? nil : pace.map { Self.tickCenter(pace: $0, width: width) }
            let hole = center.map {
                CGRect(x: $0 - Self.tick / 2 - Self.gap, y: 0, width: Self.tick + Self.gap * 2, height: height)
            } ?? .zero
            ZStack(alignment: .leading) {
                Capsule()
                    .subtracting(Path(hole))
                    .fill(isOver ? DS.Colors.spentTrack : DS.Colors.tray)
                if !isOver, dueRatio > ratio {
                    BarFill(share: dueRatio, hole: hole)
                        .fill(DS.Colors.leaf)
                    BarFill(share: dueRatio, hole: hole, inset: Self.outline)
                        .fill(DS.Colors.card)
                }
                BarFill(share: isOver ? overshoot : ratio, hole: hole)
                    .fill(isOver ? DS.Colors.spent : DS.Colors.leaf)
                    .animation(reduceMotion ? nil : DS.Motion.spring, value: ratio)
                if let center {
                    Capsule()
                        .fill(DS.Colors.textPrimary)
                        .frame(width: Self.tick, height: height + Self.tickRise * 2)
                        .position(x: center, y: height / 2)
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

private struct BarFill: Shape {
    var share: Double
    let hole: CGRect
    var inset: CGFloat = 0

    var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard share > 0 else { return Path() }
        let width = min(rect.width, max(rect.height, rect.width * share))
        return Capsule()
            .path(in: CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height).insetBy(dx: inset, dy: inset))
            .subtracting(Path(hole))
    }
}
