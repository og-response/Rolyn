import ImageIO
import SwiftUI

struct DSCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }
}

struct DSPill<Content: View>: View {
    var height: CGFloat = 40
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 8) { content }
            .padding(.horizontal, 16)
            .frame(height: height)
            .dsGlassCapsule(interactive: false)
    }
}

struct CircleIconButton: View {
    var systemName: String
    var size: CGFloat = DS.Size.iconButton
    var iconSize: CGFloat = DS.Size.iconGlyph
    var tint: Color = .white
    var background: Color?
    var usesGlass = true
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(DS.Font.system(size: iconSize, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .contentShape(Circle())
                .modifier(CircleControlSurface(background: background, usesGlass: usesGlass))
        }
        .buttonStyle(.plain)
    }
}

struct GlassIconLabel: View {
    let systemName: String
    var tint: Color = DS.Colors.textPrimary

    var body: some View {
        Image(systemName: systemName)
            .font(DS.Font.system(size: DS.Size.iconGlyph, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: DS.Size.iconButton, height: DS.Size.iconButton)
            .contentShape(Circle())
            .dsControlGlass(in: Circle())
    }
}

struct GlassIconButton: View {
    let systemName: String
    let label: String
    let identifier: String
    var tint: Color = DS.Colors.textPrimary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            GlassIconLabel(systemName: systemName, tint: tint)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    // Compact is the empty-state call to action: as wide as its label, one step shorter.
    var compact = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DS.Font.system(size: compact ? 16 : 17, weight: .semibold))
            .foregroundStyle(DS.Colors.onForest)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, compact ? 24 : 20)
            .frame(maxWidth: compact ? nil : .infinity)
            .frame(height: compact ? DS.Size.secondaryButton : DS.Size.primaryButton)
            .background(DS.Colors.forest, in: Capsule())
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(DS.Motion.quick, value: configuration.isPressed)
    }
}

// A row in a grouped card: it tints under the finger instead of giving no feedback.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(DS.Colors.textPrimary.opacity(configuration.isPressed ? 0.06 : 0))
            .animation(configuration.isPressed ? nil : DS.Motion.quick, value: configuration.isPressed)
    }
}

// A standalone card or tile that opens something: it dips slightly under the finger.
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(DS.Motion.quick, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var dsPrimary: PrimaryButtonStyle { PrimaryButtonStyle() }
    static var dsPrimaryCompact: PrimaryButtonStyle { PrimaryButtonStyle(compact: true) }
}

extension ButtonStyle where Self == RowButtonStyle {
    static var dsRow: RowButtonStyle { RowButtonStyle() }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var dsPressable: PressableButtonStyle { PressableButtonStyle() }
}

private struct CircleControlSurface: ViewModifier {
    let background: Color?
    let usesGlass: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if usesGlass {
            content.dsGlass(in: Circle(), tint: background)
        } else {
            content.background(background ?? DS.Colors.card, in: Circle())
                .overlay(Circle().strokeBorder(DS.Colors.separator, lineWidth: 1))
        }
    }
}

@MainActor
enum AvatarImageCache {
    private static let cache: NSCache<NSData, UIImage> = {
        let cache = NSCache<NSData, UIImage>()
        cache.countLimit = 96
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()
    private static let rejected: NSCache<NSData, NSNumber> = {
        let cache = NSCache<NSData, NSNumber>()
        cache.countLimit = 32
        cache.totalCostLimit = 1024 * 1024
        return cache
    }()

    static func removeAll() {
        cache.removeAllObjects()
        rejected.removeAllObjects()
    }

    static func image(for data: Data) -> UIImage? {
        let key = data as NSData
        if let cached = cache.object(forKey: key) { return cached }
        guard rejected.object(forKey: key) == nil,
              isCompleteImage(data),
              let image = UIImage(data: data)
        else {
            rejected.setObject(true, forKey: key, cost: data.count)
            return nil
        }
        cache.setObject(image, forKey: key, cost: data.count + (image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0))
        return image
    }

    /// Cheap container-level validation prevents ImageIO from repeatedly trying
    /// to decompress truncated external-storage payloads on every SwiftUI render.
    private static func isCompleteImage(_ data: Data) -> Bool {
        guard data.count >= 32, data.count <= 8_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 0
        else { return false }
        return true
    }
}

/// Brand artwork must remain fully visible inside an avatar. Wordmarks are
/// commonly much wider than the square tile, so filling the tile would crop
/// the brand name. Non-square artwork also gets a little breathing room.
struct BrandLogoImage: View {
    let image: UIImage
    let size: CGFloat

    private var inset: CGFloat {
        guard image.size.height > 0 else { return 0 }
        let aspectRatio = image.size.width / image.size.height
        return aspectRatio < 0.8 || aspectRatio > 1.25 ? size * 0.08 : 0
    }

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(
                width: max(0, size - inset * 2),
                height: max(0, size - inset * 2)
            )
            .frame(width: size, height: size)
    }
}

struct CategoryAvatar: View {
    var imageData: Data?
    var icon: String
    var colorHex: UInt32
    var size: CGFloat
    var cornerRadius: CGFloat?
    var isQuiet = false

    private var radius: CGFloat { cornerRadius ?? size * 0.32 }

    var body: some View {
        Group {
            if let imageData, let image = AvatarImageCache.image(for: imageData) {
                BrandLogoTile(image: image, side: size, cornerRadius: radius)
            } else if RolynIconCatalog.hasArtwork(for: icon) {
                RolynIconArtwork(systemName: icon, size: size * 1.12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(isQuiet ? DS.Colors.keypadKey : Color(hex: colorHex).opacity(0.10))
            } else if IconCatalog.isEmoji(icon) {
                Text(icon)
                    .font(DS.Font.system(size: size * 0.52))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(isQuiet ? DS.Colors.keypadKey : Color(hex: colorHex).opacity(0.16))
            } else if isQuiet {
                QuietTile(icon: icon, colorHex: colorHex, size: size)
            } else {
                GlossTile(icon: icon, colorHex: colorHex, size: size, cornerRadius: radius)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct QuietTile: View {
    var icon: String
    var colorHex: UInt32
    var size: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(systemName: icon)
            .font(DS.Font.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(Color(hex: TileGloss(hex: colorHex).glyph(onDark: colorScheme == .dark)))
            .frame(width: size, height: size)
            .background(DS.Colors.keypadKey)
    }
}

struct GlossTile: View {
    var icon: String
    var colorHex: UInt32
    var size: CGFloat
    var cornerRadius: CGFloat?

    var body: some View {
        let gloss = TileGloss(hex: colorHex)
        let shape = RoundedRectangle(cornerRadius: cornerRadius ?? size * 0.32, style: .continuous)
        Image(systemName: icon)
            .font(DS.Font.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(DS.Colors.glyph(onHex: colorHex))
            .frame(width: size, height: size)
            .background(
                LinearGradient(
                    colors: [Color(hex: gloss.top), Color(hex: gloss.bottom)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .shadow(.inner(color: .white.opacity(0.5), radius: 0.5, y: 1))
                .shadow(.inner(color: .black.opacity(0.12), radius: 2, y: -2)),
                in: shape
            )
    }
}

struct RowSeparator: View {
    var leadingInset: CGFloat = 70

    var body: some View {
        DS.Colors.separator
            .frame(height: 1)
            .padding(.leading, leadingInset)
    }
}

private struct SheetCloseButton: ViewModifier {
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(DS.Font.system(size: DS.Size.iconGlyph, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                }
                .accessibilityLabel("Close")
            }
        }
    }
}

private struct KeyboardDoneButton: ViewModifier {
    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
                .fontWeight(.semibold)
                .tint(DS.Colors.accent)
            }
        }
    }
}

extension View {
    func sheetCloseButton() -> some View {
        modifier(SheetCloseButton())
    }

    func keyboardDoneButton() -> some View {
        modifier(KeyboardDoneButton())
    }
}
