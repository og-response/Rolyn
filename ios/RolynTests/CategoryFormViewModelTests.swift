import XCTest
@testable import Rolyn

@MainActor
final class CategoryFormViewModelTests: XCTestCase {
    func testEditingPreservesStableIdentityAndOrdering() {
        let workspaceId = UUID()
        let original = Category(
            id: CategorySeed.ID.food,
            workspaceId: workspaceId,
            name: "Food",
            icon: "fork.knife",
            colorHex: 0xFFC432,
            key: "category.food",
            sortOrder: 10
        )
        let viewModel = CategoryFormViewModel(
            category: original,
            draft: original,
            logos: EmptyCategoryLogoProvider()
        )

        viewModel.name = "Food & Drinks"
        let edited = viewModel.makeCategory(imageData: nil)

        XCTAssertEqual(edited.id, original.id)
        XCTAssertEqual(edited.key, "category.food")
        XCTAssertEqual(edited.sortOrder, 10)
        XCTAssertEqual(edited.workspaceId, workspaceId)
    }

    func testLegacyFoodTemplateFindsStableFoodParent() throws {
        let delivery = try XCTUnwrap(CatalogPresets.categoryTemplates.first {
            $0.name == "Delivery" && $0.parentName == "Food & Drinks"
        })

        XCTAssertEqual(
            CategoryFormViewModel.resolvedParentId(
                for: delivery,
                among: CategorySeed.categories.filter { $0.parentId == nil }
            ),
            CategorySeed.ID.food
        )
    }

    func testLegacyFashionTemplateFindsStableShoppingParent() throws {
        let clothing = try XCTUnwrap(CatalogPresets.categoryTemplates.first {
            $0.name == "Clothing" && $0.parentName == "Fashion"
        })

        XCTAssertEqual(
            CategoryFormViewModel.resolvedParentId(
                for: clothing,
                among: CategorySeed.categories.filter { $0.parentId == nil }
            ),
            CategorySeed.ID.shopping
        )
    }
}

private struct EmptyCategoryLogoProvider: LogoProvider {
    func logo(forBrand name: String) async -> Data? { nil }
}
