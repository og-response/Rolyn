import Foundation

struct IncomeExpectation: Hashable, Sendable {
    var dayOfMonth: Int
    var amountMinor: Int
    var occurrences: Int
}

enum IncomePatternDetector {
    static let dayTolerance = 3
    static let stalenessDays = 45
    static let amountSpreadLimit = 2.5

    static func detect(
        incomeDays: [(day: Date, amountMinor: Int)],
        now: Date,
        calendar: Calendar = .current
    ) -> [IncomeExpectation] {
        let today = calendar.startOfDay(for: now)
        let observations = incomeDays
            .filter { $0.amountMinor > 0 && calendar.startOfDay(for: $0.day) <= today }
            .sorted { $0.day < $1.day }
        // A single deposit cannot establish a recurring monthly income.
        let requiredOccurrences = 2

        return clusters(of: observations, calendar: calendar).compactMap { cluster in
            let perMonth = Dictionary(grouping: cluster) { monthKey($0.day, calendar: calendar) }
                .compactMapValues { $0.max { $0.amountMinor < $1.amountMinor } }
            let amounts = perMonth.values.map(\.amountMinor).sorted()
            guard amounts.count >= requiredOccurrences,
                  let smallest = amounts.first,
                  let largest = amounts.last else { return nil }

            if amounts.count >= 2 {
                guard Double(largest) <= Double(smallest) * amountSpreadLimit else { return nil }
            }
            guard let latest = perMonth.values.map(\.day).max(),
                  let daysSinceLatest = calendar.dateComponents([.day], from: latest, to: today).day,
                  daysSinceLatest <= stalenessDays else { return nil }

            let days = cluster.map { calendar.component(.day, from: $0.day) }.sorted()
            return IncomeExpectation(
                dayOfMonth: days[days.count / 2],
                amountMinor: amounts[amounts.count / 2],
                occurrences: amounts.count
            )
        }
        .sorted { $0.dayOfMonth < $1.dayOfMonth }
    }

    static func expectedFlows(
        expectations: [IncomeExpectation],
        futureDays: [Date],
        skippedDaysOfMonth: [Int],
        calendar: Calendar = .current
    ) -> [Date: Int] {
        var result: [Date: Int] = [:]
        for expectation in expectations {
            let clashesWithRule = skippedDaysOfMonth.contains {
                abs($0 - expectation.dayOfMonth) <= dayTolerance
            }
            guard !clashesWithRule else { continue }

            for day in futureDays {
                let components = calendar.dateComponents([.year, .month], from: day)
                guard let year = components.year, let month = components.month else { continue }
                let occurrence = RecurringEngine.clampedDate(
                    year: year, month: month, day: expectation.dayOfMonth, calendar: calendar
                )
                if calendar.isDate(day, inSameDayAs: occurrence) {
                    result[day] = Money.saturatedAdd(
                        result[day] ?? 0,
                        expectation.amountMinor
                    )
                }
            }
        }
        return result
    }

    private static func clusters(
        of observations: [(day: Date, amountMinor: Int)],
        calendar: Calendar
    ) -> [[(day: Date, amountMinor: Int)]] {
        let byDayOfMonth = observations.sorted {
            calendar.component(.day, from: $0.day) < calendar.component(.day, from: $1.day)
        }
        var result: [[(day: Date, amountMinor: Int)]] = []
        var current: [(day: Date, amountMinor: Int)] = []
        var clusterStart = 0
        for observation in byDayOfMonth {
            let dayOfMonth = calendar.component(.day, from: observation.day)
            if current.isEmpty {
                clusterStart = dayOfMonth
            } else if dayOfMonth - clusterStart > dayTolerance {
                result.append(current)
                current = []
                clusterStart = dayOfMonth
            }
            current.append(observation)
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func monthKey(_ day: Date, calendar: Calendar) -> Int {
        let components = calendar.dateComponents([.year, .month], from: day)
        return (components.year ?? 0) * 12 + (components.month ?? 0)
    }
}
