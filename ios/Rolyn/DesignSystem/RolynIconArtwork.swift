import SwiftUI

/// Original Rolyn Soft Relief artwork. Existing model values stay as
/// SF Symbol names, so old stores and exports remain compatible.
/// The table itself lives in `RolynArtworkMap.generated.swift`.
enum RolynIconCatalog {
    static func assetName(for systemName: String) -> String? {
        RolynArtworkMap.assetBySymbol[systemName]
    }

    static func hasArtwork(for systemName: String) -> Bool {
        assetName(for: systemName) != nil
    }
}

/// Uses custom artwork when available and keeps SF Symbols as a reliable
/// fallback for user-created and less common categories.
struct RolynIconArtwork: View {
    let systemName: String
    let size: CGFloat
    var fallbackTint: Color = DS.Colors.textSecondary
    var fallbackWeight: Font.Weight = .semibold

    var body: some View {
        Group {
            if let assetName = RolynIconCatalog.assetName(for: systemName) {
                Image(assetName)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
            } else {
                Image(systemName: systemName)
                    .font(DS.Font.system(size: size * 0.48, weight: fallbackWeight))
                    .foregroundStyle(fallbackTint)
                    .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Shared tile for account/category pickers. Artwork keeps its own palette;
/// SF Symbols preserve the existing selected-colour treatment.
struct CatalogIconPickerTile: View {
    let systemName: String
    let isSelected: Bool
    let colorHex: UInt32
    var unselectedBackground: Color = DS.Colors.card

    private var usesArtwork: Bool {
        RolynIconCatalog.hasArtwork(for: systemName)
    }

    var body: some View {
        RolynIconArtwork(
            systemName: systemName,
            size: usesArtwork ? 44 : 38,
            fallbackTint: isSelected ? .white : DS.Colors.textSecondary
        )
        .frame(height: 46)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.icon, style: .continuous)
                .fill(tileBackground)
        )
        .overlay {
            if isSelected && usesArtwork {
                RoundedRectangle(cornerRadius: DS.Radius.icon, style: .continuous)
                    .strokeBorder(Color(hex: colorHex), lineWidth: 2)
            }
        }
    }

    private var tileBackground: Color {
        if !isSelected { return unselectedBackground }
        return usesArtwork ? Color(hex: colorHex).opacity(0.14) : Color(hex: colorHex)
    }
}
