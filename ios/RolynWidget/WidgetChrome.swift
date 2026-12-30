import SwiftUI
import UIKit

// The extension cannot link the app's DS: the chosen theme arrives resolved through
// WidgetStyleStore, and Sapphire stands in until the app has written it.
enum WidgetChrome {
    static let background = themed(\.background)
    static let card = themed(\.card)
    static let pill = themed(\.pill)
    static let keypadKey = themed(\.keypadKey)
    static let keypadOp = themed(\.keypadOp)
    static let hairline = adaptive(light: 0xE4E4EA, dark: 0x2C2C31)

    static let textPrimary = themed(\.textPrimary)
    static let textSecondary = themed(\.textSecondary)
    static let textTertiary = themed(\.textTertiary)
    static let textDisabled = adaptive(light: 0xA5A5AD, dark: 0x5A5A61)

    static let accent = themed(\.accent)
    static let forest = themed(\.forest)
    static let onForest = themed(\.onForest)
    static let leaf = themed(\.leaf)
    static let green = adaptive(light: 0x0B7446, dark: 0x4ADE94)
    static let spent = adaptive(light: 0xB23B12, dark: 0xFF9D73)
    static let orange = adaptive(light: 0xC06F0E, dark: 0xF0A548)

    private static let sapphire = WidgetStyle(
        light: .init(
            background: 0xF2F2F6, card: 0xFFFFFF, pill: 0xFFFFFF, keypadKey: 0xFFFFFF, keypadOp: 0xE7E7EC,
            textPrimary: 0x0B0B0F, textSecondary: 0x5C5C64, textTertiary: 0x66666E,
            accent: 0x1F62EE, forest: 0x0B0B0F, onForest: 0xFFFFFF, leaf: 0x2467F0
        ),
        dark: .init(
            background: 0x000000, card: 0x161618, pill: 0x1C1C1F, keypadKey: 0x1C1C1F, keypadOp: 0x29292D,
            textPrimary: 0xFFFFFF, textSecondary: 0xB4B4BC, textTertiary: 0x98989F,
            accent: 0x5C9DFF, forest: 0xFFFFFF, onForest: 0x0B0B0F, leaf: 0x5C9DFF
        ),
        font: AppFont.system.rawValue
    )

    private static var style: WidgetStyle {
        WidgetStyleStore.load() ?? sapphire
    }

    static func color(for status: WidgetSnapshot.BudgetSlice.Status) -> Color {
        switch status {
        case .onTrack: leaf
        case .warning: orange
        case .over: spent
        }
    }

    static func color(hex: UInt32) -> Color {
        Color(uiColor: uiColor(hex))
    }

    static func glyph(onHex hex: UInt32) -> Color {
        func linear(_ channel: UInt32) -> Double {
            let value = Double(channel & 0xFF) / 255
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(hex >> 16) + 0.7152 * linear(hex >> 8) + 0.0722 * linear(hex)
        return luminance > 0.45 ? color(hex: 0x0B0B0F) : .white
    }

    static func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        appFont.font(size: size, weight: weight)
    }

    static func figureFont(size: CGFloat) -> Font {
        appFont.figure(size: size, weight: .bold)
    }

    private static var appFont: AppFont {
        AppFont(rawValue: style.font) ?? .manrope
    }

    private static func themed(_ role: KeyPath<WidgetStyle.Palette, UInt32>) -> Color {
        Color(uiColor: UIColor { traits in
            let current = WidgetChrome.style
            return uiColor((traits.userInterfaceStyle == .dark ? current.dark : current.light)[keyPath: role])
        })
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            uiColor(traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    private static func uiColor(_ hex: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

extension View {
    func figure(size: CGFloat) -> some View {
        font(WidgetChrome.figureFont(size: size).monospacedDigit())
            .tracking(-size * 0.02)
    }
}

struct AccessoryFigure: View {
    var title: String
    var value: String
    var caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(WidgetChrome.font(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .figure(size: 17)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .widgetAccentable()
            Text(caption)
                .font(WidgetChrome.font(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LockedWidgetView: View {
    var body: some View {
        Label("Locked", systemImage: "lock.fill")
            .font(WidgetChrome.font(size: 13, weight: .semibold))
            .foregroundStyle(WidgetChrome.textSecondary)
            .widgetAccentable()
    }
}
