import SwiftUI

// Live Liquid Glass belongs to the layer that floats above content: the floating bar
// (`dsFloatingGlass`) and the controls of a screen lit by `AmbientLight`
// (`dsControlGlass`). The other names here are the solid fills most screens still
// call: a tint when given, otherwise a resting pill.
extension View {

    func dsFloatingGlass<S: InsettableShape>(in shape: S) -> some View {
        modifier(FloatingGlass(shape: shape))
    }

    func dsControlGlass<S: InsettableShape>(in shape: S, tint: Color? = nil) -> some View {
        modifier(ControlGlass(shape: shape, tint: tint))
    }

    func dsGlass<S: InsettableShape>(
        in shape: S,
        interactive: Bool = false,
        tint: Color? = nil
    ) -> some View {
        modifier(GlassFill(shape: shape, tint: tint))
    }

    func dsGlassCard(cornerRadius: CGFloat = DS.Radius.card) -> some View {
        dsGlass(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    func dsGlassCapsule(interactive: Bool = true, tint: Color? = nil) -> some View {
        dsGlass(in: Capsule(), tint: tint)
    }

    func dsGlassCapsuleID<ID: Hashable & Sendable>(
        _ id: ID,
        in namespace: Namespace.ID,
        active: Bool,
        tint: Color? = nil
    ) -> some View {
        dsGlassID(id, in: namespace, shape: Capsule(), active: active, tint: tint)
    }

    func dsGlassID<ID: Hashable & Sendable, S: InsettableShape>(
        _ id: ID,
        in namespace: Namespace.ID,
        shape: S,
        active: Bool,
        tint: Color? = nil
    ) -> some View {
        modifier(SelectedFill(shape: shape, active: active, tint: tint))
    }

    @ViewBuilder
    func dsSoftScrollEdge(_ edges: Edge.Set) -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: edges)
        } else {
            self
        }
    }

    func dsPinnedBar<Bar: View>(edge: VerticalEdge, spacing: CGFloat? = nil, @ViewBuilder content: () -> Bar) -> some View {
        modifier(PinnedBar(edge: edge, spacing: spacing, bar: content()))
    }
}

private struct PinnedBar<Bar: View>: ViewModifier {
    let edge: VerticalEdge
    let spacing: CGFloat?
    let bar: Bar

    @State private var touchesTheScreenEdge = false

    func body(content: Content) -> some View {
        pinned(content)
            .onGeometryChange(for: Bool.self) { proxy in
                edge == .top && proxy.safeAreaInsets.top < DS.Spacing.s
            } action: { touchesTheScreenEdge = $0 }
    }

    @ViewBuilder
    private func pinned(_ content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.safeAreaBar(edge: edge, spacing: spacing) { paddedBar }
        } else {
            content.safeAreaInset(edge: edge, spacing: 0) {
                paddedBar.frame(maxWidth: .infinity).background { SoftBarBackground(edge: edge) }
            }
        }
    }

    private var paddedBar: some View {
        bar.padding(.top, touchesTheScreenEdge ? DS.Spacing.s : 0)
    }
}

private struct FloatingGlass<S: InsettableShape>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            content
                .glassEffect(.regular, in: shape)
                .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.14), radius: 20, y: 12)
        } else {
            content.dsSurface(in: shape, fill: DS.Colors.cardElevated, elevation: .raised)
        }
    }
}

private struct ControlGlass<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S
    let tint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            content.glassEffect(.regular.tint(tint).interactive(), in: shape)
        } else {
            content.dsSurface(in: shape, fill: tint ?? DS.Colors.pill)
        }
    }
}

private struct GlassFill<S: InsettableShape>: ViewModifier {
    let shape: S
    let tint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let tint {
            content.background(tint, in: shape)
        } else {
            content.dsSurface(in: shape, fill: DS.Colors.pill)
        }
    }
}

private struct SelectedFill<S: InsettableShape>: ViewModifier {
    let shape: S
    let active: Bool
    let tint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        if !active {
            content
        } else if let tint {
            content.background(tint, in: shape)
        } else {
            content.dsSurface(in: shape, fill: DS.Colors.trayThumb)
        }
    }
}

private struct SoftBarBackground: View {
    let edge: VerticalEdge

    var body: some View {
        Rectangle()
            .fill(.ultraThinMaterial)
            .mask {
                LinearGradient(
                    stops: [.init(color: .black, location: 0.5), .init(color: .clear, location: 1)],
                    startPoint: edge == .top ? .top : .bottom,
                    endPoint: edge == .top ? .bottom : .top
                )
            }
            .padding(edge == .top ? .bottom : .top, -DS.Spacing.l)
            .ignoresSafeArea(edges: edge == .top ? .top : .bottom)
            .allowsHitTesting(false)
    }
}

struct ControlGlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

struct DSGlassGroup<Content: View>: View {
    var spacing: CGFloat = 0
    @ViewBuilder var content: Content

    var body: some View { content }
}
