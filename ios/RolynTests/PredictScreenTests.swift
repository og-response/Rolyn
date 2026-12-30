import XCTest
import SwiftUI
@testable import Rolyn

@MainActor
final class PredictScreenTests: XCTestCase {

    /// Visual review fixtures use synthetic transactions, never a personal ledger.
    func testForecastLayoutSnapshots() async throws {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let accountStore: any AccountStore = store
        let account = try await accountStore.all()[0]
        let calendar = Calendar.current
        let now = deps.clock.now
        try await store.save(income(2_650_000,
            on: calendar.date(byAdding: .day, value: -65, to: now)!, account: account))
        for offset in 0..<60 {
            let date = calendar.date(byAdding: .day, value: -offset, to: now)!
            try await store.save(expense(offset % 7 == 0 ? 38_000 : 21_000, on: date, account: account))
        }
        let settings = AppSettings.shared
        let originalAccount = settings.selectedAccountId
        defer { settings.selectedAccountId = originalAccount }
        settings.selectedAccountId = account.id
        let model = HomeViewModel(deps: deps, settings: settings)
        await model.refresh()
        try await waitForPrediction(model)
        XCTAssertFalse(model.forecast.predictionForecastPoints.isEmpty)

        for width in [320, 375, 414, 768] {
            let content = PredictInsightView(viewModel: model, deps: deps, onDismiss: {})
                .environment(\.colorScheme, .dark)
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let originalKeyWindow = scene.windows.first(where: \.isKeyWindow)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: width, height: 960)
            let host = UIHostingController(rootView: content.frame(width: CGFloat(width), height: 960))
            window.rootViewController = host
            window.overrideUserInterfaceStyle = .dark
            window.makeKeyAndVisible()
            host.view.frame = window.bounds
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(500))
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
            }
            window.isHidden = true
            originalKeyWindow?.makeKey()
            let attachment = XCTAttachment(image: image)
            attachment.name = "Forecast-dark-\(width)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    private func makeViewModel(
        seed: (RolynStore, Account, Calendar, Date) async throws -> Void
    ) async throws -> HomeViewModel {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let accountStore: any AccountStore = store
        let account = try await accountStore.all()[0]
        try await seed(store, account, Calendar.current, deps.clock.now)

        let settings = AppSettings.shared
        settings.selectedAccountId = account.id
        let viewModel = HomeViewModel(deps: deps, settings: settings)
        await viewModel.refresh()
        try await waitForPrediction(viewModel)
        return viewModel
    }

    private func waitForPrediction(_ viewModel: HomeViewModel) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        while viewModel.forecast.isLoading, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(viewModel.forecast.isLoading, "the forecast did not finish")
    }

    private func expense(
        _ minor: Int,
        on date: Date,
        account: Account
    ) -> Rolyn.Transaction {
        Rolyn.Transaction(
            id: UUID(),
            money: Money(amountMinor: minor, currency: account.currency),
            kind: .expense,
            date: date,
            accountId: account.id,
            categoryId: nil,
            comment: "",
            needsReview: false,
            recurringRuleId: nil
        )
    }

    private func income(
        _ minor: Int,
        on date: Date,
        account: Account
    ) -> Rolyn.Transaction {
        Rolyn.Transaction(
            id: UUID(),
            money: Money(amountMinor: minor, currency: account.currency),
            kind: .income,
            date: date,
            accountId: account.id,
            categoryId: nil,
            comment: "",
            needsReview: false,
            recurringRuleId: nil
        )
    }

    func testSpendingAndBalanceFiguresMatchTheirSeries() async throws {
        let viewModel = try await makeViewModel { store, account, calendar, now in
            try await store.save(income(500_000, on: calendar.date(byAdding: .day, value: -80, to: now)!, account: account))
            for offset in 0..<70 {
                let day = calendar.date(byAdding: .day, value: -offset, to: now)!
                try await store.save(expense(1_500, on: day, account: account))
            }
        }

        let spending = viewModel.forecast.projectedSpendingPoints
        XCTAssertEqual(spending.first?.valueMinor, 0)
        XCTAssertEqual(
            viewModel.forecast.expectedExpensesText,
            Formatters.money(minor: try XCTUnwrap(spending.last).valueMinor,
                             currency: try XCTUnwrap(viewModel.selectedAccount).currency)
        )
        XCTAssertTrue(zip(spending, spending.dropFirst()).allSatisfy { $0.valueMinor <= $1.valueMinor })
        XCTAssertEqual(viewModel.forecast.remainingBalanceTitle, "Left after spending")
        XCTAssertFalse(viewModel.forecast.predictionActualPoints.isEmpty)
        XCTAssertFalse(viewModel.forecast.predictionForecastPoints.isEmpty, "the forecast should build")
        XCTAssertEqual(
            viewModel.forecast.predictionForecastPoints.count,
            viewModel.forecast.predictionLowPoints.count,
            "the band is aligned to the forecast"
        )
        XCTAssertEqual(
            viewModel.forecast.predictionActualPoints.last?.valueMinor,
            viewModel.forecast.predictionForecastPoints.first?.valueMinor,
            "the lines meet on today"
        )
        XCTAssertLessThan(
            viewModel.forecast.predictionForecastPoints.last!.valueMinor,
            viewModel.forecast.predictionForecastPoints.first!.valueMinor,
            "spending pulls the balance down"
        )
        XCTAssertTrue(
            viewModel.forecast.predictedBalanceCaptionText.hasPrefix("Expected on"),
            "the caption under the number: \(viewModel.forecast.predictedBalanceCaptionText)"
        )
        XCTAssertTrue(
            viewModel.forecast.forecastStateText.hasPrefix("Projected"),
            "a healthy forecast spells out its horizon: \(viewModel.forecast.forecastStateText)"
        )
        XCTAssertTrue(viewModel.forecast.spendingTrendValueText.hasSuffix("/day"))
        XCTAssertFalse(viewModel.forecast.lowestBalanceText.isEmpty)
    }

    func testClosedPeriodSaysPeriodEndedNotMissingHistory() async throws {
        let viewModel = try await makeViewModel { store, account, calendar, now in
            for offset in 0..<70 {
                let day = calendar.date(byAdding: .day, value: -offset, to: now)!
                try await store.save(expense(1_500, on: day, account: account))
            }
        }

        await viewModel.forecast.selectPeriod(.lastMonth)
        try await waitForPrediction(viewModel)

        XCTAssertTrue(viewModel.forecast.predictionForecastPoints.isEmpty)
        XCTAssertEqual(viewModel.forecast.forecastStateText, "This period has already ended — nothing left to forecast")
        XCTAssertTrue(
            viewModel.forecast.predictedBalanceCaptionText.hasPrefix("Closing balance · period ended"),
            "the caption under the number: \(viewModel.forecast.predictedBalanceCaptionText)"
        )
        XCTAssertFalse(
            viewModel.forecast.forecastExplanationText.contains("takes"),
            "there must be no \"need more history\": \(viewModel.forecast.forecastExplanationText)"
        )
    }

    /// The projection horizon is rolling, not the calendar period: even a period
    /// spanning ±200 days projects only the rolling window (no income to anchor a
    /// payday horizon here), and the screen spells out how far it looks ahead.
    func testFarFuturePeriodUsesRollingHorizonAndSaysSo() async throws {
        var period = StatsPeriod.thisMonth
        let viewModel = try await makeViewModel { store, account, calendar, now in
            for offset in 0..<70 {
                let day = calendar.date(byAdding: .day, value: -offset, to: now)!
                try await store.save(expense(1_500, on: day, account: account))
            }
            let start = calendar.date(byAdding: .day, value: -200, to: now)!
            let end = calendar.date(byAdding: .day, value: 200, to: now)!
            period = .custom(start...end)
        }

        await viewModel.forecast.selectPeriod(period)
        try await waitForPrediction(viewModel)

        XCTAssertLessThanOrEqual(
            viewModel.forecast.predictionForecastPoints.count,
            BalanceForecaster.maxHorizonDays + 1,
            "the forward forecast is bounded by the horizon"
        )
        XCTAssertLessThanOrEqual(
            viewModel.forecast.predictionActualPoints.count,
            BalanceForecaster.maxHorizonDays,
            "actuals back are bounded by the same horizon"
        )
        XCTAssertTrue(
            viewModel.forecast.forecastStateText.hasPrefix("Projected"),
            "the rolling horizon is spelled out: \(viewModel.forecast.forecastStateText)"
        )
    }

    func testRecognisedSalaryAppearsInBalanceAndExplanation() async throws {
        let viewModel = try await makeViewModel { store, account, calendar, now in
            for offset in 0..<100 {
                let day = calendar.date(byAdding: .day, value: -offset, to: now)!
                try await store.save(expense(2_000, on: day, account: account))
                if calendar.component(.day, from: day) == 25 {
                    try await store.save(income(400_000, on: day, account: account))
                }
            }
        }

        XCTAssertTrue(
            viewModel.forecast.forecastExplanationText.contains("recognized from your own history"),
            "the explanation says nothing about salary: \(viewModel.forecast.forecastExplanationText)"
        )
        XCTAssertTrue(
            viewModel.forecast.predictionForecastPoints.contains { point in
                guard let index = viewModel.forecast.predictionForecastPoints.firstIndex(of: point),
                      index > 0 else { return false }
                return point.valueMinor > viewModel.forecast.predictionForecastPoints[index - 1].valueMinor
            },
            "on the payout day the balance should jump"
        )
    }
}
