import Foundation

struct TileGloss: Hashable, Sendable {
    let top: UInt32
    let bottom: UInt32

    init(hex: UInt32) {
        let base = HSB(hex: hex)
        let turn = Self.isNeutral(hex) ? 0 : 8.0
        top = HSB(
            hue: base.hue(movedToward: [60, 180, 300], by: turn),
            saturation: base.saturation * 0.76,
            brightness: min(1, base.brightness * 1.05 + 0.08)
        ).hex
        bottom = HSB(
            hue: base.hue(movedToward: [0, 120, 240], by: turn),
            saturation: min(1, base.saturation * 1.15),
            brightness: base.brightness * 0.92
        ).hex
    }

    static func isNeutral(_ hex: UInt32) -> Bool { HSB(hex: hex).saturation <= 0.15 }

    func glyph(onDark: Bool) -> UInt32 {
        var color = HSB(hex: onDark ? top : bottom)
        for _ in 0..<Self.contrastSteps where Self.contrast(color.hex, onDark ? Self.darkKey : Self.lightKey) < Self.glyphContrast {
            if !onDark {
                color.brightness *= 0.95
            } else if color.brightness < 1 {
                color.brightness = min(1, color.brightness + 0.05)
            } else {
                color.saturation *= 0.9
            }
        }
        return color.hex
    }

    static let glyphContrast = 3.0
    static let lightKey = ThemePalette.sapphireLight.keypadKey
    static let darkKey = ThemePalette.sapphireDark.keypadKey
    private static let contrastSteps = 30

    static func contrast(_ first: UInt32, _ second: UInt32) -> Double {
        let pair = [luminance(first), luminance(second)].sorted()
        return (pair[1] + 0.05) / (pair[0] + 0.05)
    }

    static func luminance(_ hex: UInt32) -> Double {
        func linear(_ channel: UInt32) -> Double {
            let value = Double(channel & 0xFF) / 255
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(hex >> 16) + 0.7152 * linear(hex >> 8) + 0.0722 * linear(hex)
    }
}

private struct HSB {
    var hue: Double
    var saturation: Double
    var brightness: Double

    init(hue: Double, saturation: Double, brightness: Double) {
        self.hue = hue
        self.saturation = saturation
        self.brightness = brightness
    }

    init(hex: UInt32) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        let high = max(red, green, blue)
        let range = high - min(red, green, blue)

        brightness = high
        saturation = high > 0 ? range / high : 0
        guard range > 0 else {
            hue = 0
            return
        }
        let sector: Double
        if high == red {
            sector = (green - blue) / range
        } else if high == green {
            sector = (blue - red) / range + 2
        } else {
            sector = (red - green) / range + 4
        }
        hue = HSB.wrapped(sector * 60)
    }

    var hex: UInt32 {
        let position = hue / 60
        let sector = Int(position) % 6
        let fraction = position - position.rounded(.down)
        let low = brightness * (1 - saturation)
        let falling = brightness * (1 - saturation * fraction)
        let rising = brightness * (1 - saturation * (1 - fraction))
        let (red, green, blue) = switch sector {
        case 0: (brightness, rising, low)
        case 1: (falling, brightness, low)
        case 2: (low, brightness, rising)
        case 3: (low, falling, brightness)
        case 4: (rising, low, brightness)
        default: (brightness, low, falling)
        }
        return HSB.channel(red) << 16 | HSB.channel(green) << 8 | HSB.channel(blue)
    }

    func hue(movedToward anchors: [Double], by limit: Double) -> Double {
        let distances = anchors.map { HSB.wrapped($0 - hue + 180) - 180 }
        guard let nearest = distances.min(by: { abs($0) < abs($1) }) else { return hue }
        return HSB.wrapped(hue + min(max(nearest, -limit), limit))
    }

    private static func wrapped(_ degrees: Double) -> Double {
        let remainder = degrees.truncatingRemainder(dividingBy: 360)
        return remainder < 0 ? remainder + 360 : remainder
    }

    private static func channel(_ value: Double) -> UInt32 {
        UInt32((min(max(value, 0), 1) * 255).rounded())
    }
}
