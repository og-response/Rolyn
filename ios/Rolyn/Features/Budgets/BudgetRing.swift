import SwiftUI

struct BudgetRing: View {
    let ratio: Double
    let overshoot: Double
    let dueRatio: Double
    let isOver: Bool
    let pace: Double?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let width: CGFloat = 16

    private var tickPace: Double? { isOver ? nil : pace }

    var body: some View {
        ZStack {
            Circle()
                .inset(by: Self.width / 2)
                .stroke(isOver ? DS.Colors.spentTrack : DS.Colors.tray, lineWidth: Self.width)
            if !isOver, dueRatio > ratio {
                RingArc(share: dueRatio, width: Self.width)
                    .fill(DS.Colors.leaf)
                RingArc(share: dueRatio, width: Self.width, inset: PaceBar.outline)
                    .fill(DS.Colors.card)
            }
            RingArc(share: isOver ? overshoot : ratio, width: Self.width)
                .fill(isOver ? DS.Colors.spent : DS.Colors.leaf)
        }
        .mask { RingWindow(pace: tickPace, width: Self.width).fill(style: FillStyle(eoFill: true)) }
        .overlay {
            if let tickPace {
                RingTick(pace: tickPace, width: PaceBar.tick, rise: PaceBar.tickRise, ring: Self.width)
                    .fill(DS.Colors.textPrimary)
            }
        }
        .animation(reduceMotion ? nil : DS.Motion.spring, value: [ratio, overshoot, dueRatio, pace ?? 0])
        .accessibilityHidden(true)
    }
}

private struct RingArc: Shape {
    var share: Double
    let width: CGFloat
    var inset: CGFloat = 0

    var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard share > 0 else { return Path() }
        let radius = (min(rect.width, rect.height) - width) / 2
        let cap = width / 2 / (2 * .pi * radius)
        var line = Path()
        line.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY), radius: radius,
            startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * max(0.001, min(1, share) - cap)),
            clockwise: false
        )
        return line.strokedPath(StrokeStyle(lineWidth: width - inset * 2, lineCap: .round))
    }
}

private struct RingTick: Shape {
    var pace: Double
    let width: CGFloat
    let rise: CGFloat
    let ring: CGFloat

    var animatableData: Double {
        get { pace }
        set { pace = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let mark = CGRect(x: -width / 2, y: -side / 2 - rise, width: width, height: ring + rise * 2)
        return Path(roundedRect: mark, cornerRadius: width / 2)
            .applying(CGAffineTransform(rotationAngle: 2 * .pi * pace))
            .applying(CGAffineTransform(translationX: rect.midX, y: rect.midY))
    }
}

private struct RingWindow: Shape {
    let pace: Double?
    let width: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        if let pace {
            path.addPath(RingTick(pace: pace, width: PaceBar.tick + PaceBar.gap * 2, rise: 1, ring: width).path(in: rect))
        }
        return path
    }
}
