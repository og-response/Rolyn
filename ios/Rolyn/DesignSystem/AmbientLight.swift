import SwiftUI

struct AmbientLight: View {
    let color: Color

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack(alignment: .top) {
            DS.Colors.background
            if contrast != .increased {
                EllipticalGradient(
                    stops: Self.falloff.map { stop in
                        .init(color: color.opacity(stop.strength * peak), location: stop.location)
                    },
                    center: .top,
                    startRadiusFraction: 0,
                    endRadiusFraction: 1
                )
                .frame(height: Self.reach)
                .padding(.horizontal, -Self.spill)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var peak: Double { scheme == .dark ? 0.34 : 0.26 }

    private static let reach: CGFloat = 440
    private static let spill: CGFloat = 120

    private static let falloff: [(location: Double, strength: Double)] = [
        (0, 1), (0.2, 0.82), (0.4, 0.5), (0.6, 0.23), (0.8, 0.06), (1, 0),
    ]
}
