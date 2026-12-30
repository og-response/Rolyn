import XCTest
import SwiftUI
@testable import Rolyn

@MainActor
final class CategoryWheelTests: XCTestCase {
    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    func testTheMiddleTileIsTheChosenOneHoweverSoonItIsChosen() async throws {
        let deps = try await makeDeps()
        for delay in [nil, 0, 10, 30, 60, 120, 250, 600] {
            let viewModel = try open(deps)
            if let delay { try await Task.sleep(for: .milliseconds(delay)) }
            let bills = try XCTUnwrap(viewModel.visibleCategories.first { $0.name == "Bills" })
            viewModel.selectedCategoryId = bills.id
            try await expectMiddle(of: viewModel, "chosen after \(delay.map(String.init) ?? "no") ms")
        }
    }

    func testTheMiddleTileFollowsAChangeOfKind() async throws {
        let viewModel = try open(try await makeDeps())
        try await Task.sleep(for: .milliseconds(300))
        viewModel.selectedCategoryId = try XCTUnwrap(viewModel.visibleCategories.last).id
        for kind in [AddTransactionViewModel.EntryKind.income, .expense, .transfer, .expense] {
            viewModel.kind = kind
            guard kind != .transfer else {
                try await Task.sleep(for: .milliseconds(300))
                continue
            }
            try await expectMiddle(of: viewModel, "\(kind)")
            viewModel.selectedCategoryId = try XCTUnwrap(viewModel.visibleCategories.last).id
            try await expectMiddle(of: viewModel, "last of \(kind)")
        }
    }

    func testTheMiddleTileIsRightWhenTheDataArrivesAfterTheScreen() async throws {
        for pause in [0, 5, 20, 80] {
            let viewModel = try open(try await makeDeps(warm: false))
            XCTAssertTrue(viewModel.visibleCategories.isEmpty)
            for _ in 0..<100 where viewModel.visibleCategories.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            try await Task.sleep(for: .milliseconds(pause))
            viewModel.selectedCategoryId = try XCTUnwrap(viewModel.visibleCategories.last).id
            try await expectMiddle(of: viewModel, "late data, \(pause) ms")
        }
    }

    private func makeDeps(warm: Bool = true) async throws -> AppDependencies {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        deps.invalidateTransactionEntryData()
        if warm { _ = try await deps.transactionEntryData() }
        return deps
    }

    private func open(_ deps: AppDependencies) throws -> AddTransactionViewModel {
        window?.isHidden = true
        let view = AddTransactionView(deps: deps) { _ in }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.windowLevel = .normal + 1
        window.isHidden = false
        window.layoutIfNeeded()
        self.window = window
        return view.viewModel
    }

    private func expectMiddle(
        of viewModel: AddTransactionViewModel, _ moment: String, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let chosen = try XCTUnwrap(viewModel.visibleCategories.firstIndex { $0.id == viewModel.selectedRootCategory?.id })
        var middle: Int?
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(50))
            middle = wheel(in: window).map {
                Int((($0.contentOffset.x + $0.adjustedContentInset.left) / DS.Size.wheelTile).rounded())
            }
            if middle == chosen { return }
        }
        XCTAssertEqual(middle, chosen, moment, file: file, line: line)
    }

    private func wheel(in view: UIView?) -> UIScrollView? {
        guard let view else { return nil }
        if let scroll = view as? UIScrollView, scroll.adjustedContentInset.left > DS.Size.wheelTile { return scroll }
        return view.subviews.lazy.compactMap { self.wheel(in: $0) }.first
    }
}
