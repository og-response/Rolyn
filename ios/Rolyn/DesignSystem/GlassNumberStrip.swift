import SwiftUI

struct GlassNumberStrip: View {
    let range: ClosedRange<Int>
    @Binding var selection: Int
    var caption: ((Int) -> String)? = nil
    /// Identifies the selected circle's glass so the thumb liquid-morphs across
    /// the strip when the selection changes.
    @Namespace private var selectionNamespace

    private let itemWidth: CGFloat = 54
    private let itemHeight: CGFloat = 54

    var body: some View {
        VStack(spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    DSGlassGroup(spacing: 12) {
                        HStack(spacing: 8) {
                            ForEach(Array(range), id: \.self) { value in
                                item(value)
                                    .id(value)
                            }
                        }
                        .scrollTargetLayoutCompat()
                        .padding(.horizontal, 20)
                    }
                }
                .scrollBehaviorCompat()
                .onAppear {
                    proxy.scrollTo(selection, anchor: .center)
                }
                .onChange(of: selection) { _, newValue in
                    withAnimation(DS.Motion.snappy) {
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }

            if let caption {
                Text(caption(selection))
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .contentTransition(.numericText())
                    .animation(DS.Motion.snappy, value: selection)
            }
        }
    }

    private func item(_ value: Int) -> some View {
        let isSelected = value == selection
        return Button {
            selection = value
            HapticsEngine.shared.keyTap()
        } label: {
            Text("\(value)")
                .font(DS.Font.system(size: 18, weight: isSelected ? .bold : .medium, design: .rounded))
                .foregroundStyle(isSelected ? DS.Colors.onForest : DS.Colors.textSecondary)
                .frame(width: itemWidth, height: itemHeight)
                .dsGlassID(
                    value,
                    in: selectionNamespace,
                    shape: Circle(),
                    active: isSelected,
                    tint: DS.Colors.forest
                )
                .overlay {
                    if !isSelected {
                        Circle().strokeBorder(DS.Colors.hairline, lineWidth: 1)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .animation(DS.Motion.snappy, value: isSelected)
    }
}

private extension View {
    @ViewBuilder
    func scrollTargetLayoutCompat() -> some View {
        if #available(iOS 17.0, *) {
            scrollTargetLayout()
        } else {
            self
        }
    }

    @ViewBuilder
    func scrollBehaviorCompat() -> some View {
        if #available(iOS 17.0, *) {
            scrollTargetBehavior(.viewAligned)
        } else {
            self
        }
    }
}
