import SwiftUI

struct BudgetProgressBar: View {
    let ratio: Double
    let tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shownRatio = 0.0

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(tint)
                    .frame(width: max(0, min(1, shownRatio)) * proxy.size.width)
            }
        }
        .frame(height: 8)
        .dsGlass(
            in: Capsule(),
            interactive: false,
            tint: DS.Colors.tray
        )
        .onAppear {
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.7).delay(0.25)) { shownRatio = ratio }
        }
        .onChange(of: ratio) { _, newRatio in
            withAnimation(reduceMotion ? nil : DS.Motion.spring) { shownRatio = newRatio }
        }
    }
}
