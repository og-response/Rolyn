import SwiftUI

struct IconColorPicker: View {
    @Binding var icon: String
    @Binding var colorHex: UInt32
    let icons: [String]

    var body: some View {
        VStack(spacing: 28) {
            section("Color") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 8), spacing: 10) {
                    ForEach(CatalogPresets.colors, id: \.self) { value in
                        Button {
                            colorHex = value
                            HapticsEngine.shared.keyTap()
                        } label: {
                            Circle()
                                .fill(Color(hex: value))
                                .frame(height: 34)
                                .overlay(
                                    Circle().strokeBorder(
                                        .white, lineWidth: value == colorHex ? 2.5 : 0
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            section("Icon") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                    ForEach(icons, id: \.self) { symbol in
                        Button {
                            icon = symbol
                            HapticsEngine.shared.keyTap()
                        } label: {
                            CatalogIconPickerTile(
                                systemName: symbol,
                                isSelected: symbol == icon,
                                colorHex: colorHex
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textSecondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
