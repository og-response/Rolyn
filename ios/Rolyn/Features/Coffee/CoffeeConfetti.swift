import SwiftUI

struct CoffeeConfetti: View {
    let cups: Int
    @State private var start: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let duration = 2.4
    private static let colors = [
        DS.Colors.Icon.orange, DS.Colors.Icon.pink, DS.Colors.Icon.blue, DS.Colors.Icon.green, DS.Colors.Icon.purple,
    ]

    var body: some View {
        ZStack {
            if let start {
                TimelineView(.animation) { timeline in
                    Canvas { context, size in
                        draw(in: &context, size: size, seconds: timeline.date.timeIntervalSince(start))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: cups) { if !reduceMotion { start = .now } }
        .task(id: start) {
            guard start != nil, (try? await Task.sleep(for: .seconds(Self.duration))) != nil else { return }
            start = nil
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, seconds: Double) {
        let time = min(max(seconds, 0), Self.duration)
        context.opacity = min(1, (Self.duration - time) / 0.8)
        for index in 0..<60 {
            let angle = 2 * .pi * (Double(index) * 0.7548776662).truncatingRemainder(dividingBy: 1)
            let distance = 40 + 220 * (Double(index) * 0.5698402910).truncatingRemainder(dividingBy: 1)
            let reach = 1 - exp(-3 * time)
            let x = size.width / 2 + cos(angle) * distance * reach
            let y = size.height / 2 + sin(angle) * distance * reach + 90 * time * time
            var piece = context
            piece.translateBy(x: x, y: y)
            piece.rotate(by: .radians(angle + time * (index.isMultiple(of: 2) ? 5 : -5)))
            piece.fill(
                Path(roundedRect: CGRect(x: -4, y: -2.5, width: 8, height: 5), cornerRadius: 1.5),
                with: .color(Self.colors[index % Self.colors.count])
            )
        }
    }
}
