import UIKit
import XCTest
@testable import Rolyn

final class CatalogPresetsIconTests: XCTestCase {

    func testEveryPresetIconResolvesToSystemSymbol() {
        let presetIcons = (CatalogPresets.expenseCategoryGroups + CatalogPresets.incomeCategoryGroups)
            .flatMap { [$0.icon] + $0.children.map(\.icon) }
        let allIcons = CatalogPresets.accountIcons + CatalogPresets.categoryIcons + presetIcons

        for name in Set(allIcons) {
            XCTAssertNotNil(UIImage(systemName: name), "SF Symbol \"\(name)\" does not exist")
        }
    }
}
