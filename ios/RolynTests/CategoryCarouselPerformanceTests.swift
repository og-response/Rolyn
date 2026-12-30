import XCTest
@testable import Rolyn

@MainActor
final class CategoryCarouselPerformanceTests: XCTestCase {

    private let frames = 120

    private func makeViewModel() async throws -> AddTransactionViewModel {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        let viewModel = AddTransactionViewModel(deps: deps)
        await viewModel.load()
        return viewModel
    }

    private func elapsed(_ label: String, _ body: () -> Void) -> Double {
        let start = ContinuousClock.now
        body()
        let duration = ContinuousClock.now - start
        let ms = Double(duration.components.seconds) * 1_000
            + Double(duration.components.attoseconds) / 1e15
        print(String(format: "PERF %@: %.2f ms (%d frames)", label, ms, frames))
        return ms
    }

    func testCatalogIsSeededForMeasurement() async throws {
        let viewModel = try await makeViewModel()
        XCTAssertGreaterThan(viewModel.categories.count, 30, "measurement needs a realistic catalog")
        XCTAssertGreaterThan(viewModel.visibleCategories.count, 5)
    }

    func testCarouselReadsStayCheapAcrossFrames() async throws {
        let viewModel = try await makeViewModel()
        let root = try XCTUnwrap(
            viewModel.visibleCategories.first { !viewModel.subcategories(of: $0.id).isEmpty }
        )
        viewModel.selectRootCategory(root)

        var sink = 0
        let ms = elapsed("carousel frame reads") {
            for _ in 0..<frames {
                sink += viewModel.isShowingSubcategoryContext ? 1 : 0
                sink += viewModel.selectedRootSubcategories.count
                for category in viewModel.visibleCategories
                where category.id == viewModel.selectedRootCategory?.id {
                    sink += 1
                }
            }
        }
        XCTAssertGreaterThan(sink, 0)

        let perFrame = ms / Double(frames)
        print(String(format: "PERF per frame: %.3f ms", perFrame))
        XCTAssertLessThan(
            perFrame, 0.5,
            "reading carousel data eats the frame budget: \(perFrame) ms"
        )
    }

    func testScrubbingThroughRootsStaysCheap() async throws {
        let viewModel = try await makeViewModel()
        let roots = viewModel.visibleCategories
        XCTAssertGreaterThan(roots.count, 3)

        var sink = 0
        let ms = elapsed("scrub roots") {
            for frame in 0..<frames {
                let category = roots[frame % roots.count]
                viewModel.focusRootCategory(category)
                sink += viewModel.visibleCategories.count
                sink += viewModel.isShowingSubcategoryContext ? 1 : 0
            }
        }
        XCTAssertGreaterThan(sink, 0)

        let perFrame = ms / Double(frames)
        print(String(format: "PERF per frame: %.3f ms", perFrame))
        XCTAssertLessThan(
            perFrame, 0.5,
            "scrolling the root carousel eats the frame budget: \(perFrame) ms"
        )
    }
}
