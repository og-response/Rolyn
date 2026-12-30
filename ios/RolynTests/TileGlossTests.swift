import XCTest
@testable import Rolyn

final class TileGlossTests: XCTestCase {

    func testTheTileRunsFromALighterTopToADeeperBottom() {
        for hex: UInt32 in [0x1D6FE8, 0xE0559B, 0x2FA84C, 0xF0A73C, 0x8B5E3C, 0xA463D8] {
            let gloss = TileGloss(hex: hex)
            XCTAssertGreaterThan(luminance(gloss.top), luminance(hex), String(hex, radix: 16))
            XCTAssertLessThan(luminance(gloss.bottom), luminance(hex), String(hex, radix: 16))
        }
    }

    func testAGreyCategoryStaysGrey() {
        let gloss = TileGloss(hex: 0x808080)
        for hex in [gloss.top, gloss.bottom] {
            XCTAssertEqual(hex >> 16 & 0xFF, hex >> 8 & 0xFF)
            XCTAssertEqual(hex >> 8 & 0xFF, hex & 0xFF)
        }
    }

    func testExtremeColoursStayInRange() {
        XCTAssertEqual(TileGloss(hex: 0xFFFFFF).top, 0xFFFFFF)
        XCTAssertEqual(TileGloss(hex: 0x000000).bottom, 0x000000)
        XCTAssertLessThanOrEqual(TileGloss(hex: 0xFF0000).top, 0xFFFFFF)
    }

    func testTheApprovedYellowDeepensTowardOrange() {
        let bottom = TileGloss(hex: 0xFFC432).bottom
        XCTAssertGreaterThan(bottom >> 16 & 0xFF, 0xE0)
        XCTAssertLessThan(bottom >> 8 & 0xFF, 0xA0)
        XCTAssertLessThan(bottom & 0xFF, 0x20)
    }

    func testAQuietGlyphStaysReadableInBothLooks() {
        for hex: UInt32 in [0xFFC432, 0xF0A73C, 0x1D6FE8, 0xE0559B, 0x2FA84C, 0x3A3A42, 0x000000, 0xFFFFFF] {
            let gloss = TileGloss(hex: hex)
            let name = String(hex, radix: 16)
            XCTAssertGreaterThanOrEqual(
                TileGloss.contrast(gloss.glyph(onDark: false), TileGloss.lightKey), TileGloss.glyphContrast, name
            )
            XCTAssertGreaterThanOrEqual(
                TileGloss.contrast(gloss.glyph(onDark: true), TileGloss.darkKey), TileGloss.glyphContrast, name
            )
        }
    }

    private func luminance(_ hex: UInt32) -> Double {
        0.2126 * Double(hex >> 16 & 0xFF) + 0.7152 * Double(hex >> 8 & 0xFF) + 0.0722 * Double(hex & 0xFF)
    }
}
