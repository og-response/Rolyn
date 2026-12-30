import SwiftUI

enum SurfaceElevation {
    case rest
    case raised
}

private struct SurfaceBackground<S: InsettableShape>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let shape: S
    let fill: Color
    let elevation: SurfaceElevation

    func body(content: Content) -> some View {
        content.background {
            shape.fill(fill)
                .shadow(color: shadow, radius: raised ? 18 : 12, y: raised ? 10 : 6)
        }
    }

    private var raised: Bool { elevation == .raised }

    // A shadow is invisible on a black ground; there the lighter fill does the separating.
    private var shadow: Color {
        guard scheme != .dark else { return .black.opacity(raised ? 0.5 : 0) }
        return Color(hex: 0x141428, opacity: raised ? 0.13 : 0.055)
    }
}

extension View {
    func dsSurface<S: InsettableShape>(
        in shape: S,
        fill: Color = DS.Colors.card,
        elevation: SurfaceElevation = .rest
    ) -> some View {
        modifier(SurfaceBackground(shape: shape, fill: fill, elevation: elevation))
    }

    func dsSurfaceCard(cornerRadius: CGFloat = DS.Radius.hero, elevated: Bool = false) -> some View {
        dsSurface(
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            fill: elevated ? DS.Colors.cardElevated : DS.Colors.card,
            elevation: elevated ? .raised : .rest
        )
    }

    func dsSurfaceCircle() -> some View {
        dsSurface(in: Circle(), fill: DS.Colors.pill)
    }

    func dsSurfaceCapsule(elevated: Bool = true) -> some View {
        dsSurface(
            in: Capsule(),
            fill: elevated ? DS.Colors.cardElevated : DS.Colors.pill,
            elevation: elevated ? .raised : .rest
        )
    }
}

extension View {
    // Scrolled content fades out at the top edge instead of printing over a pinned
    // header, or over the status bar when `underStatusBar` sits the fade just above the view.
    func topScrollFade(height: CGFloat = 12, underStatusBar: Bool = false) -> some View {
        mask(alignment: .top) {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: height)
                Color.black
            }
            .padding(.top, underStatusBar ? -height : 0)
            .padding(.bottom, -160)
        }
    }
}
