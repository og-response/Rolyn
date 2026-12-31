import SwiftUI
import UIKit

enum DS {

    enum Font {
        @MainActor
        static func system(
            size: CGFloat,
            weight: SwiftUI.Font.Weight = .regular,
            design: SwiftUI.Font.Design = .default
        ) -> SwiftUI.Font {
            let scaled = size * AppSettings.shared.textSize.scale
            switch design {
            case .monospaced: return .system(size: scaled, weight: weight, design: .monospaced)
            case .rounded: return AppSettings.shared.font.figure(size: scaled, weight: weight)
            default: return AppSettings.shared.font.font(size: scaled, weight: weight)
            }
        }

        enum Role {
            case entry, hero, gauge, question, key, title, headline, amount, body, label, caption, tag
        }

        @MainActor
        static func role(_ role: Role) -> SwiftUI.Font {
            switch role {
            case .entry: system(size: 64, weight: .bold, design: .rounded)
            case .hero: system(size: Size.heroAmount, weight: .bold, design: .rounded)
            case .gauge: system(size: 36, weight: .bold, design: .rounded)
            case .question: system(size: 28, weight: .bold)
            case .key: system(size: 24, weight: .semibold, design: .rounded)
            case .title: system(size: 20, weight: .semibold)
            case .headline: system(size: 17, weight: .semibold)
            case .amount: system(size: 17, weight: .semibold, design: .rounded)
            case .body: system(size: 17)
            case .label: system(size: 15, weight: .semibold)
            case .caption: system(size: 13)
            case .tag: system(size: 11, weight: .medium)
            }
        }
    }

    enum Colors {

        static let background = themed(\.background)
        static let card = themed(\.card)
        static let cardElevated = themed(\.cardElevated)
        static let pill = themed(\.pill)
        static let tray = themed(\.tray)
        static let trayThumb = adaptive(light: 0xFFFFFF, dark: 0x48484E)
        static let keypadKey = themed(\.keypadKey)
        static let keypadOp = themed(\.keypadOp)

        static let textPrimary = themed(\.textPrimary)
        static let textSecondary = themed(\.textSecondary)
        static let textTertiary = themed(\.textTertiary)
        static let textDisabled = adaptive(light: 0xA5A5AD, dark: 0x5A5A61)

        static let accent = themed(\.accent)
        static let forest = themed(\.forest)
        static let onForest = themed(\.onForest)
        static let leaf = themed(\.leaf)
        static let leafSoft = themed(\.leafSoft)
        static let badge = themed(\.badge)
        static let onBadge = themed(\.onBadge)
        static let green = adaptive(light: 0x0B7446, dark: 0x4ADE94)
        static let greenTint = adaptive(light: 0xDDF6E8, dark: 0x0F3021)
        static let spent = adaptive(light: 0xB23B12, dark: 0xFF9D73)
        static let spentTint = adaptive(light: 0xFFE9DF, dark: 0x3A1F14)
        static let spentTrack = spent.opacity(0.22)
        static let orange = adaptive(light: 0xC06F0E, dark: 0xF0A548)
        static let blue = adaptive(light: 0x2E6FDB, dark: 0x82A9F6)

        enum Icon {
            static let blue = adaptive(light: 0x2E7BF6, dark: 0x3A7CEF)
            static let indigo = adaptive(light: 0x5A5AD6, dark: 0x6464DC)
            static let teal = adaptive(light: 0x0E9A8C, dark: 0x11978A)
            static let green = adaptive(light: 0x3A9737, dark: 0x3A9A38)
            static let orange = adaptive(light: 0xC06F0E, dark: 0xC8760F)
            static let pink = adaptive(light: 0xD9418C, dark: 0xDA4A91)
            static let purple = adaptive(light: 0x8A4FD6, dark: 0x9159DA)
            static let red = adaptive(light: 0xE0483F, dark: 0xDC4A40)
        }

        static let onIcon = Color.white
        static let onIconInk = Color(hex: 0x0B0B0F)

        static func glyph(onHex hex: UInt32) -> Color {
            TileGloss.luminance(hex) > 0.7 ? onIconInk : onIcon
        }

        static let separator = adaptiveColor(
            light: UIColor(hex: 0x0B0B0F).withAlphaComponent(0.07),
            dark: UIColor.white.withAlphaComponent(0.09)
        )
        static let hairline = adaptive(light: 0xE4E4EA, dark: 0x2C2C31)

        private static func themed(_ role: KeyPath<ThemePalette, UInt32>) -> Color {
            Color(uiColor: UIColor { traits in
                let palette = traits[ThemeTrait.self].palette(dark: traits.userInterfaceStyle == .dark)
                return UIColor(hex: palette[keyPath: role])
            })
        }

        private static func adaptive(light: UInt32, dark: UInt32) -> Color {
            adaptiveColor(light: UIColor(hex: light), dark: UIColor(hex: dark))
        }

        private static func adaptiveColor(light: UIColor, dark: UIColor) -> Color {
            Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark ? dark : light
            })
        }
    }

    enum Radius {
        static let chip: CGFloat = 10
        static let icon: CGFloat = 10
        static let field: CGFloat = 18
        static let pill: CGFloat = 22
        static let key: CGFloat = 16
        static let tile: CGFloat = 22
        static let card: CGFloat = 26
        static let hero: CGFloat = 26
    }

    enum Spacing {
        static let margin: CGFloat = 16
        static let chartMargin: CGFloat = 8
        static let cardPadding: CGFloat = 20

        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 16
        static let l: CGFloat = 24
        static let xl: CGFloat = 32
    }

    enum Size {
        static let iconButton: CGFloat = 44
        static let crowdedIconButton: CGFloat = 40
        static let iconGlyph: CGFloat = 16
        static let primaryButton: CGFloat = 56
        static let secondaryButton: CGFloat = 48
        static let heroAmount: CGFloat = 52
        static let row: CGFloat = 64
        static let rowIcon: CGFloat = 44
        static let childIcon: CGFloat = 32
        static let wheelTile: CGFloat = 56
        static let chip: CGFloat = 36
        static let key: CGFloat = 48
        static let compactKey: CGFloat = 40
        static let budgetRing: CGFloat = 60
        static let heroRing: CGFloat = 224
        static let bar: CGFloat = 8
        static let heroBar: CGFloat = 12
        static let floatingAction: CGFloat = 58
        static let floatingVoice: CGFloat = 66
        static let floatingBarSpace = floatingVoice + Spacing.s * 3 + Spacing.m
    }

    enum Motion {
        static let snappy: Animation = .snappy(duration: 0.22, extraBounce: 0.02)
        static let quick: Animation = .snappy(duration: 0.16)
        static let spring: Animation = .spring(response: 0.32, dampingFraction: 0.86)
        static let appear: Animation = .easeOut(duration: 0.28)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
