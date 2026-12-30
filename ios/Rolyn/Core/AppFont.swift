import SwiftUI

enum AppFont: String, CaseIterable, Identifiable, Sendable {
    case manrope
    case system
    case inter
    case golos
    case onest
    case plex
    case geologica
    case rubik
    case nunito
    case sourceSerif
    case jetBrainsMono

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manrope: "Manrope"
        case .system: "SF Pro"
        case .inter: "Inter"
        case .golos: "Golos Text"
        case .onest: "Onest"
        case .plex: "IBM Plex Sans"
        case .geologica: "Geologica"
        case .rubik: "Rubik"
        case .nunito: "Nunito"
        case .sourceSerif: "Source Serif"
        case .jetBrainsMono: "JetBrains Mono"
        }
    }

    func font(size: CGFloat, weight: Font.Weight) -> Font {
        guard let name = postScriptName(weight) else { return .system(size: size, weight: weight) }
        return .custom(name, fixedSize: size)
    }

    // SF Pro sets figures at the weight asked for. The bundled fonts run heavier in
    // digits, so theirs drop one step.
    func figure(size: CGFloat, weight: Font.Weight) -> Font {
        guard self != .system else { return .system(size: size, weight: weight) }
        let lighter: Font.Weight = switch weight {
        case .heavy: .bold
        case .bold: .semibold
        default: weight
        }
        return font(size: size, weight: lighter)
    }

    // The nearest named instance of the bundled variable font, a tie going to the heavier
    // one: exact weights, no SwiftUI weight matching.
    func postScriptName(_ weight: Font.Weight) -> String? {
        guard let instances = Self.instances[self] else { return nil }
        let wanted = Self.cssWeight(weight)
        let nearest = instances.keys.min { a, b in
            abs(a - wanted) == abs(b - wanted) ? a > b : abs(a - wanted) < abs(b - wanted)
        }
        return nearest.flatMap { instances[$0] }
    }

    private static func cssWeight(_ weight: Font.Weight) -> Int {
        switch weight {
        case .ultraLight: 100
        case .thin: 200
        case .light: 300
        case .medium: 500
        case .semibold: 600
        case .bold: 700
        case .heavy: 800
        case .black: 900
        default: 400
        }
    }

    // As iOS registers them. Where a file names no instances (Inter, Golos, Geologica,
    // Rubik), iOS derives the name from the default one, e.g. Inter-Regular_Bold.
    private static let instances: [AppFont: [Int: String]] = [
        .manrope: [
            200: "Manrope-ExtraLight", 300: "Manrope-Light", 400: "Manrope-Regular", 500: "Manrope-Medium",
            600: "Manrope-SemiBold", 700: "Manrope-Bold", 800: "Manrope-ExtraBold",
        ],
        .inter: [
            300: "Inter-Regular_Light", 400: "Inter-Regular", 500: "Inter-Regular_Medium",
            600: "Inter-Regular_SemiBold", 700: "Inter-Regular_Bold", 800: "Inter-Regular_ExtraBold",
            900: "Inter-Regular_Black",
        ],
        .golos: [
            400: "GolosText-Regular", 500: "GolosText-Regular_Medium", 600: "GolosText-Regular_SemiBold",
            700: "GolosText-Regular_Bold", 800: "GolosText-Regular_ExtraBold", 900: "GolosText-Regular_Black",
        ],
        .onest: [
            300: "Onest-Light", 400: "Onest-Regular", 500: "Onest-Medium", 600: "Onest-SemiBold",
            700: "Onest-Bold", 800: "Onest-ExtraBold", 900: "Onest-Black",
        ],
        .plex: [
            300: "IBMPlexSans-Light", 400: "IBMPlexSans-Regular", 500: "IBMPlexSans-Medium",
            600: "IBMPlexSans-SemiBold", 700: "IBMPlexSans-Bold",
        ],
        .geologica: [
            300: "Geologica-Thin_Light", 400: "Geologica-Thin_Regular", 500: "Geologica-Thin_Medium",
            600: "Geologica-Thin_SemiBold", 700: "Geologica-Thin_Bold", 800: "Geologica-Thin_ExtraBold",
            900: "Geologica-Thin_Black",
        ],
        .rubik: [
            300: "Rubik-Light", 400: "Rubik-Light_Regular", 500: "Rubik-Light_Medium",
            600: "Rubik-Light_SemiBold", 700: "Rubik-Light_Bold", 800: "Rubik-Light_ExtraBold",
            900: "Rubik-Light_Black",
        ],
        .nunito: [
            300: "Nunito-Light", 400: "Nunito-Regular", 500: "Nunito-Medium", 600: "Nunito-SemiBold",
            700: "Nunito-Bold", 800: "Nunito-ExtraBold", 900: "Nunito-Black",
        ],
        .sourceSerif: [
            300: "SourceSerif4Roman-Light", 400: "SourceSerif4Roman-Regular", 500: "SourceSerif4Roman-Medium",
            600: "SourceSerif4Roman-SemiBold", 700: "SourceSerif4Roman-Bold",
            800: "SourceSerif4Roman-ExtraBold", 900: "SourceSerif4Roman-Black",
        ],
        .jetBrainsMono: [
            300: "JetBrainsMonoRoman-Light", 400: "JetBrainsMono-Regular", 500: "JetBrainsMonoRoman-Medium",
            700: "JetBrainsMonoRoman-Bold", 800: "JetBrainsMonoRoman-ExtraBold",
        ],
    ]
}
