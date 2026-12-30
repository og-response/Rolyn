import SwiftUI
import UIKit

extension DS {
    enum Theme: String, CaseIterable, Identifiable, Sendable {
        case sapphire
        case lagoon
        case meadow
        case heather
        case saffron
        case graphite

        var id: String { rawValue }

        var title: String {
            switch self {
            case .sapphire: "Sapphire"
            case .lagoon: "Lagoon"
            case .meadow: "Meadow"
            case .heather: "Heather"
            case .saffron: "Saffron"
            case .graphite: "Graphite"
            }
        }

        var subtitle: String {
            switch self {
            case .sapphire: "Clear blue"
            case .lagoon: "Sea teal"
            case .meadow: "Fresh green"
            case .heather: "Soft violet"
            case .saffron: "Warm amber"
            case .graphite: "Quiet monochrome"
            }
        }

        func palette(dark: Bool) -> ThemePalette {
            switch self {
            case .sapphire: dark ? .sapphireDark : .sapphireLight
            case .lagoon: dark ? .lagoonDark : .lagoonLight
            case .meadow: dark ? .meadowDark : .meadowLight
            case .heather: dark ? .heatherDark : .heatherLight
            case .saffron: dark ? .saffronDark : .saffronLight
            case .graphite: dark ? .graphiteDark : .graphiteLight
            }
        }
    }
}

// Money colours (income, spent, transfer, warning) stay out of here on purpose:
// every theme reads the same amounts the same way.
struct ThemePalette {
    let background: UInt32
    let card: UInt32
    let cardElevated: UInt32
    let pill: UInt32
    let tray: UInt32
    let keypadKey: UInt32
    let keypadOp: UInt32
    let textPrimary: UInt32
    let textSecondary: UInt32
    let textTertiary: UInt32
    let forest: UInt32
    let onForest: UInt32
    let accent: UInt32
    let leaf: UInt32
    let leafSoft: UInt32
    let badge: UInt32
    let onBadge: UInt32
}

extension ThemePalette {
    static func light(accent: UInt32, leaf: UInt32, leafSoft: UInt32) -> ThemePalette {
        ThemePalette(
            background: 0xF2F2F6, card: 0xFFFFFF, cardElevated: 0xFFFFFF, pill: 0xFFFFFF, tray: 0xE7E7EC,
            keypadKey: 0xFFFFFF, keypadOp: 0xE7E7EC,
            textPrimary: 0x0B0B0F, textSecondary: 0x5C5C64, textTertiary: 0x66666E,
            forest: 0x0B0B0F, onForest: 0xFFFFFF,
            accent: accent, leaf: leaf, leafSoft: leafSoft, badge: leaf, onBadge: 0xFFFFFF
        )
    }

    static func dark(accent: UInt32, leaf: UInt32, leafSoft: UInt32) -> ThemePalette {
        ThemePalette(
            background: 0x000000, card: 0x161618, cardElevated: 0x242428, pill: 0x1C1C1F, tray: 0x29292D,
            keypadKey: 0x1C1C1F, keypadOp: 0x29292D,
            textPrimary: 0xFFFFFF, textSecondary: 0xB4B4BC, textTertiary: 0x98989F,
            forest: 0xFFFFFF, onForest: 0x0B0B0F,
            accent: accent, leaf: leaf, leafSoft: leafSoft, badge: leaf, onBadge: 0x0B0B0F
        )
    }

    static let sapphireLight = light(accent: 0x1F62EE, leaf: 0x2467F0, leafSoft: 0xE3ECFE)
    static let sapphireDark = dark(accent: 0x5C9DFF, leaf: 0x5C9DFF, leafSoft: 0x14233F)
    static let lagoonLight = light(accent: 0x0B6E88, leaf: 0x0C8FB0, leafSoft: 0xDDF1F6)
    static let lagoonDark = dark(accent: 0x5FD8EA, leaf: 0x3FC3DA, leafSoft: 0x0E2C33)
    static let meadowLight = light(accent: 0x22752F, leaf: 0x2F9E44, leafSoft: 0xE0F4E3)
    static let meadowDark = dark(accent: 0x8FE388, leaf: 0x5FCB58, leafSoft: 0x14301A)
    static let heatherLight = light(accent: 0x6438DC, leaf: 0x7446EA, leafSoft: 0xECE5FD)
    static let heatherDark = dark(accent: 0xB9A2FF, leaf: 0x9C7BFF, leafSoft: 0x271C47)
    static let saffronLight = light(accent: 0x9A4B00, leaf: 0xD96400, leafSoft: 0xFFEBD6)
    static let saffronDark = dark(accent: 0xFFB84D, leaf: 0xFF9F2E, leafSoft: 0x3A2409)
    static let graphiteLight = light(accent: 0x3C3C42, leaf: 0x6C6C78, leafSoft: 0xE4E4EA)
    static let graphiteDark = dark(accent: 0xD4D4DA, leaf: 0xB4B4BE, leafSoft: 0x2C2C31)
}

struct ThemeTrait: UITraitDefinition {
    static let defaultValue = DS.Theme.sapphire
    static let affectsColorAppearance = true
    static let identifier = "com.rolyn.app.theme"
}

// Bridged so SwiftUI redraws themed colours everywhere, including screens that sat
// under a full-screen cover while the theme changed.
private struct ThemeKey: UITraitBridgedEnvironmentKey {
    static let defaultValue = ThemeTrait.defaultValue

    static func read(from traitCollection: UITraitCollection) -> DS.Theme {
        traitCollection[ThemeTrait.self]
    }

    static func write(to mutableTraits: inout UIMutableTraits, value: DS.Theme) {
        mutableTraits[ThemeTrait.self] = value
    }
}

extension EnvironmentValues {
    var dsTheme: DS.Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}
