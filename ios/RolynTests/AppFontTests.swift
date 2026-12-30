import CoreText
import SwiftUI
import UIKit
import XCTest
@testable import Rolyn

final class AppFontTests: XCTestCase {

    func testEveryBundledWeightResolvesToARegisteredInstance() throws {
        let weights: [Font.Weight] = [.regular, .medium, .semibold, .bold, .heavy]
        for font in AppFont.allCases where font != .system {
            let resolved = try weights.map { weight -> Double in
                let name = try XCTUnwrap(font.postScriptName(weight))
                let uiFont = try XCTUnwrap(UIFont(name: name, size: 17), "\(name) is not registered")
                let traits = CTFontCopyTraits(uiFont as CTFont) as NSDictionary
                return try XCTUnwrap(traits[kCTFontWeightTrait] as? Double, name)
            }
            XCTAssertEqual(resolved, resolved.sorted(), "\(font.title) weights are out of order")
            XCTAssertLessThan(resolved[0], resolved[3], "\(font.title) draws regular and bold alike")
        }
    }

    func testAMissingWeightFallsToTheNearestInstance() {
        XCTAssertEqual(AppFont.jetBrainsMono.postScriptName(.semibold), "JetBrainsMonoRoman-Bold")
        XCTAssertEqual(AppFont.plex.postScriptName(.heavy), "IBMPlexSans-Bold")
        XCTAssertEqual(AppFont.golos.postScriptName(.light), "GolosText-Regular")
        XCTAssertNil(AppFont.system.postScriptName(.bold))
    }
}
