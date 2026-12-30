import SwiftUI

struct PaceBar: View {
    let ratio: Double
    let overshoot: Double
    let isOver: Bool
    let pace: Double
    var height: CGFloat = DS.Size.bar

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let tick: CGFloat = 3

    private enum Layout {
        static let gap: CGFloat = 2
        static let tickRise: CGFloat = 4
    }

    static func tickCenter(pace: Double, width: CGFloat) -> CGFloat {
        min(max(pace * width, tick / 2), width - tick / 2)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let center = Self.tickCenter(pace: pace, width: width)
            let hole = isOver ? CGRect.zero : CGRect(
                x: center - Self.tick / 2 - Layout.gap, y: 0, width: Self.tick + Layout.gap * 2, height: height
            )
            ZStack(alignment: .leading) {
                Capsule()
                    .subtracting(Path(hole))
                    .fill(isOver ? DS.Colors.spentTrack : DS.Colors.tray)
                BarFill(share: isOver ? overshoot : ratio, hole: hole)
                    .fill(isOver ? DS.Colors.spent : DS.Colors.leaf)
                    .animation(reduceMotion ? nil : DS.Motion.spring, value: ratio)
                if !isOver {
                    Capsule()
                        .fill(DS.Colors.textPrimary)
                        .frame(width: Self.tick, height: height + Layout.tickRise * 2)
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

    var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard share > 0 else { return Path() }
        let width = min(rect.width, max(rect.height, rect.width * share))
        return Capsule()
            .path(in: CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height))
            .subtracting(Path(hole))
    }
}
