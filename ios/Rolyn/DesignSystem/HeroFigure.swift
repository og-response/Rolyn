import SwiftUI

extension View {
    func fadesUnderHeader() -> some View {
        visualEffect { content, proxy in
            let hidden = -proxy.frame(in: .scrollView(axis: .vertical)).minY
            return content.opacity(1 - min(1, max(0, hidden / max(1, proxy.size.height * 0.75))))
        }
    }
}

struct HeroAmount: View {
    let text: String
    let valueMinor: Int
    var color: Color = DS.Colors.textPrimary

    var body: some View {
        Text(text.isEmpty ? "—" : text)
            .font(DS.Font.role(.hero))
            .tracking(-1.6)
            .monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .contentTransition(.numericText(value: Double(valueMinor)))
            .frame(maxWidth: .infinity)
    }
}
