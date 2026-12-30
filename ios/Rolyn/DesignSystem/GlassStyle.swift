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
}

private struct FloatingGlass<S: InsettableShape>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.dsSurface(in: shape, fill: DS.Colors.cardElevated, elevation: .raised)
        } else {
            content
                .glassEffect(.regular, in: shape)
                .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.14), radius: 20, y: 12)
        }
    }
}

private struct ControlGlass<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S
    let tint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.dsSurface(in: shape, fill: tint ?? DS.Colors.pill)
        } else {
            content.glassEffect(.regular.tint(tint).interactive(), in: shape)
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

struct DSGlassGroup<Content: View>: View {
    var spacing: CGFloat = 0
    @ViewBuilder var content: Content

    var body: some View { content }
}
