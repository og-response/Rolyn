import XCTest
@testable import Rolyn

final class StatsPeriodTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return c
    }()

    private var now: Date {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 7; comps.day = 15; comps.hour = 12
        comps.timeZone = TimeZone(identifier: "Europe/Warsaw")
        return calendar.date(from: comps)!
    }

    private let mondayStart = PeriodSettings(firstWeekday: 2, startDayOfMonth: 1)
    private let sundayStart = PeriodSettings(firstWeekday: 1, startDayOfMonth: 1)

    private func days(in range: ClosedRange<Date>) -> Int {
        var cal = calendar
        cal.firstWeekday = 2
        let start = cal.startOfDay(for: range.lowerBound)
        let end = cal.startOfDay(for: range.upperBound)
        return (cal.dateComponents([.day], from: start, to: end).day ?? 0) + 1
    }

    private func ymd(_ date: Date) -> DateComponents {
        calendar.dateComponents([.year, .month, .day], from: date)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        var comps = DateComponents()
        comps.year = year; comps.month = month; comps.day = day; comps.hour = hour
        comps.timeZone = TimeZone(identifier: "Europe/Warsaw")
        return calendar.date(from: comps)!
    }

    func testPreviousMonthPresetTitle() {
        XCTAssertEqual(StatsPeriod.lastMonth.listTitle, "Previous month")
    }

    func testCalendarQuarter() {
        let settings = PeriodSettings(firstWeekday: 2, startDayOfMonth: 18)
        let quarter = StatsPeriod.thisQuarter
        let current = quarter.range(now: now, settings: settings, calendar: calendar)
        XCTAssertEqual(current.lowerBound, date(2026, 7, 1, hour: 0))
        XCTAssertEqual(current.upperBound, date(2026, 10, 1, hour: 0).addingTimeInterval(-0.001))
        XCTAssertEqual(quarter.title(now: now, settings: settings, calendar: calendar), "Q3 2026")
        let past = quarter.range(offset: -3, now: now, settings: settings, calendar: calendar)
        XCTAssertEqual(past.lowerBound, date(2025, 10, 1, hour: 0))
        XCTAssertEqual(past.upperBound, date(2026, 1, 1, hour: 0).addingTimeInterval(-0.001))
        XCTAssertEqual(quarter.title(offset: -3, now: now, settings: settings, calendar: calendar), "Q4 2025")
        XCTAssertEqual(
            quarter.previousRange(now: now, settings: settings, calendar: calendar)?.lowerBound,
            date(2026, 4, 1, hour: 0)
        )
        XCTAssertEqual(quarter.range(now: date(2026, 12, 31), calendar: calendar).lowerBound, date(2026, 10, 1, hour: 0))
        XCTAssertTrue(quarter.isShiftable)
        XCTAssertTrue(StatsPeriod.allCases.contains(quarter))
    }

    func testSalaryMonthBoundary() {
        let settings = PeriodSettings(firstWeekday: 2, startDayOfMonth: 18)
        let boundary = date(2026, 9, 18, hour: 0)
        let previous = StatsPeriod.lastMonth.range(now: boundary, settings: settings, calendar: calendar)
        let current = StatsPeriod.thisMonth.range(now: boundary, settings: settings, calendar: calendar)
        XCTAssertEqual(previous.lowerBound, date(2026, 8, 18, hour: 0))
        XCTAssertEqual(previous.upperBound, boundary.addingTimeInterval(-0.001))
        XCTAssertEqual(current.lowerBound, boundary)
        XCTAssertEqual(current.upperBound, date(2026, 10, 18, hour: 0).addingTimeInterval(-0.001))
        XCTAssertFalse(previous.contains(boundary))
        XCTAssertTrue(current.contains(boundary))
        XCTAssertEqual(
            StatsPeriod.thisMonth.range(now: boundary.addingTimeInterval(-1), settings: settings, calendar: calendar),
            previous
        )
    }

    func testPreviousMonthTracksEveryConfiguredStartDayAcrossTheYear() {
        for year in [2026, 2028] {
            for month in 1...12 {
                for startDay in 1...31 {
                    let settings = PeriodSettings(firstWeekday: 2, startDayOfMonth: startDay)
                    let first = date(year, month, 1, hour: 0)
                    let day = min(startDay, calendar.range(of: .day, in: .month, for: first)!.count)
                    let boundary = date(year, month, day, hour: 0)
                    let previous = StatsPeriod.lastMonth.range(now: boundary, settings: settings, calendar: calendar)
                    let previousMonth = calendar.date(byAdding: .month, value: -1, to: first)!
                    let previousDay = min(startDay, calendar.range(of: .day, in: .month, for: previousMonth)!.count)
                    let expectedStart = calendar.date(byAdding: .day, value: previousDay - 1, to: previousMonth)!
                    XCTAssertEqual(previous.lowerBound, expectedStart)
                    XCTAssertEqual(previous.upperBound, boundary.addingTimeInterval(-0.001))
                    XCTAssertEqual(previous, StatsPeriod.thisMonth.range(offset: -1, now: boundary, settings: settings, calendar: calendar))
                }
            }
        }
    }

    func testTodayIsSingleDay() {
        let range = StatsPeriod.today.range(now: now, settings: mondayStart, calendar: calendar)
        XCTAssertEqual(days(in: range), 1)
        XCTAssertTrue(range.contains(now))
        XCTAssertEqual(ymd(range.lowerBound).day, 15)
    }

    func testYesterdayIsPreviousDay() {
        let range = StatsPeriod.yesterday.range(now: now, settings: mondayStart, calendar: calendar)
        XCTAssertEqual(days(in: range), 1)
        XCTAssertEqual(ymd(range.lowerBound).day, 14)
    }

    func testTodayShiftsBack() {
        let range = StatsPeriod.today.range(offset: -3, now: now, settings: mondayStart, calendar: calendar)
        XCTAssertEqual(ymd(range.lowerBound).day, 12)
    }

    func testThisWeekStartsMonday() {
        let range = StatsPeriod.thisWeek.range(now: now, settings: mondayStart, calendar: calendar)
        XCTAssertEqual(days(in: range), 7)
        XCTAssertEqual(ymd(range.lowerBound).day, 13)
    }

    func testThisWeekStartsSundayWhenConfigured() {
        let range = StatsPeriod.thisWeek.range(now: now, settings: sundayStart, calendar: calendar)
        XCTAssertEqual(days(in: range), 7)
        XCTAssertEqual(ymd(range.lowerBound).day, 12, "the week from Sunday the 12th")
    }

    func testLast7DaysIncludesToday() {
        let range = StatsPeriod.last7Days.range(now: now, settings: mondayStart, calendar: calendar)
        XCTAssertEqual(days(in: range), 7)
        XCTAssertTrue(range.contains(now))
        XCTAssertEqual(ymd(range.lowerBound).day, 9, "from the 9th to the 15th")
    }

    func testLast30DaysLength() {
        let range = StatsPeriod.last30Days.range(now: now, settings: mondayStart, calendar: calendar)
        XCTAssertEqual(days(in: range), 30)
        XCTAssertTrue(range.contains(now))
    }

    func testLast30DaysOffsetMovesWholeWindow() {
        let current = StatsPeriod.last30Days.range(now: now, settings: mondayStart, calendar: calendar)
        let previous = StatsPeriod.last30Days.range(offset: -1, now: now, settings: mondayStart, calendar: calendar)
        XCTAssertLessThan(previous.upperBound, current.lowerBound)
        XCTAssertEqual(days(in: previous), 30)
    }

    func testThisMonthStartsFirst() {
        let range = StatsPeriod.thisMonth.range(now: now, settings: mondayStart, calendar: calendar)
        XCTAssertEqual(ymd(range.lowerBound).day, 1)
        XCTAssertEqual(ymd(range.lowerBound).month, 7)
        XCTAssertEqual(days(in: range), 31)
    }

    func testLastMonthIsJune() {
        let range = StatsPeriod.lastMonth.range(now: now, settings: mondayStart, calendar: calendar)
        XCTAssertEqual(ymd(range.lowerBound).month, 6)
        XCTAssertEqual(days(in: range), 30)
    }

    func testCustomStartDayOfMonthShiftsBoundaries() {
        let settings = PeriodSettings(firstWeekday: 2, startDayOfMonth: 5)
        let range = StatsPeriod.thisMonth.range(now: now, settings: settings, calendar: calendar)
        XCTAssertEqual(ymd(range.lowerBound).day, 5)
        XCTAssertEqual(ymd(range.lowerBound).month, 7)
        XCTAssertEqual(ymd(range.upperBound).day, 4)
        XCTAssertEqual(ymd(range.upperBound).month, 8)
    }

    func testCustomStartDayBeforeAnchorUsesPreviousMonth() {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 7; comps.day = 2; comps.hour = 12
        comps.timeZone = TimeZone(identifier: "Europe/Warsaw")
        let earlyJuly = calendar.date(from: comps)!

        let settings = PeriodSettings(firstWeekday: 2, startDayOfMonth: 5)
        let range = StatsPeriod.thisMonth.range(now: earlyJuly, settings: settings, calendar: calendar)
        XCTAssertEqual(ymd(range.lowerBound).month, 6)
        XCTAssertEqual(ymd(range.lowerBound).day, 5)
    }

    func testStartDay31ClampsInShortMonths() {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 2; comps.day = 28; comps.hour = 12
        comps.timeZone = TimeZone(identifier: "Europe/Warsaw")
        let lateFeb = calendar.date(from: comps)!

        let settings = PeriodSettings(firstWeekday: 2, startDayOfMonth: 31)
        let range = StatsPeriod.thisMonth.range(now: lateFeb, settings: settings, calendar: calendar)
        XCTAssertEqual(ymd(range.lowerBound).month, 2)
        XCTAssertEqual(ymd(range.lowerBound).day, 28, "Feb 28 — the last day of a short month")
    }

    func testStartDay31BeforeAnchorFallsBackToPreviousMonth() {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 2; comps.day = 10; comps.hour = 12
        comps.timeZone = TimeZone(identifier: "Europe/Warsaw")
        let earlyFeb = calendar.date(from: comps)!

        let settings = PeriodSettings(firstWeekday: 2, startDayOfMonth: 31)
        let range = StatsPeriod.thisMonth.range(now: earlyFeb, settings: settings, calendar: calendar)
        XCTAssertEqual(ymd(range.lowerBound).month, 1)
        XCTAssertEqual(ymd(range.lowerBound).day, 31)
    }

    func testStartDay30InFebruaryClamps() {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 3; comps.day = 5; comps.hour = 12
        comps.timeZone = TimeZone(identifier: "Europe/Warsaw")
        let earlyMarch = calendar.date(from: comps)!

        let settings = PeriodSettings(firstWeekday: 2, startDayOfMonth: 30)
        let range = StatsPeriod.thisMonth.range(now: earlyMarch, settings: settings, calendar: calendar)
        XCTAssertEqual(ymd(range.lowerBound).month, 2)
        XCTAssertEqual(ymd(range.lowerBound).day, 28)
    }

    func testEveryStartDayProducesValidRange() {
        for day in 1...31 {
            let settings = PeriodSettings(firstWeekday: 2, startDayOfMonth: day)
            let range = StatsPeriod.thisMonth.range(now: now, settings: settings, calendar: calendar)
            XCTAssertLessThan(range.lowerBound, range.upperBound, "day \(day) produced an empty range")
            XCTAssertTrue(range.contains(now), "day \(day): the current date is outside the period")
        }
    }

    func testClampedMonthBoundaryHasNoGapWhenFollowingMonthIsLonger() {
        for startDay in 29...31 {
            let settings = PeriodSettings(firstWeekday: 2, startDayOfMonth: startDay)
            for day in 28...31 {
                guard let march = calendar.date(from: DateComponents(
                    timeZone: calendar.timeZone,
                    year: 2026, month: 3, day: day, hour: 12
                )) else { continue }
                let range = StatsPeriod.thisMonth.range(
                    now: march, settings: settings, calendar: calendar
                )
                XCTAssertTrue(
                    range.contains(march),
                    "start day \(startDay), 2026-03-\(day) must belong to exactly one current period"
                )
            }
        }
    }

    func testAdjacentClampedPeriodsMeetWithoutOverlap() {
        let settings = PeriodSettings(firstWeekday: 2, startDayOfMonth: 31)
        let february = calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: 2026, month: 2, day: 28, hour: 12
        ))!
        let current = StatsPeriod.thisMonth.range(
            now: february, settings: settings, calendar: calendar
        )
        let next = StatsPeriod.thisMonth.range(
            offset: 1, now: february, settings: settings, calendar: calendar
        )
        XCTAssertEqual(ymd(current.upperBound).day, 30)
        XCTAssertEqual(ymd(current.upperBound).month, 3)
        XCTAssertEqual(ymd(next.lowerBound).day, 31)
        XCTAssertEqual(ymd(next.lowerBound).month, 3)
    }

    func testSpecificMonthRespectsStartDay() {
        let settings = PeriodSettings(firstWeekday: 2, startDayOfMonth: 15)
        let range = StatsPeriod.month(year: 2026, month: 3)
            .range(now: now, settings: settings, calendar: calendar)
        XCTAssertEqual(ymd(range.lowerBound).month, 3)
        XCTAssertEqual(ymd(range.lowerBound).day, 15)
    }

    func testSpecificMonth() {
        let range = StatsPeriod.month(year: 2026, month: 3)
            .range(now: now, settings: mondayStart, calendar: calendar)
        XCTAssertEqual(ymd(range.lowerBound).year, 2026)
        XCTAssertEqual(ymd(range.lowerBound).month, 3)
        XCTAssertEqual(days(in: range), 31, "March — 31 days")
    }

    func testRollingMonthsSpan() {
        let three = StatsPeriod.last3Months.range(now: now, settings: mondayStart, calendar: calendar)
        XCTAssertEqual(ymd(three.lowerBound).month, 5, "May–July")
        XCTAssertEqual(ymd(three.upperBound).month, 7)

        let twelve = StatsPeriod.last12Months.range(now: now, settings: mondayStart, calendar: calendar)
        XCTAssertEqual(ymd(twelve.lowerBound).year, 2025)
        XCTAssertEqual(ymd(twelve.lowerBound).month, 8)
    }

    func testThisYear() {
        let range = StatsPeriod.thisYear.range(now: now, settings: mondayStart, calendar: calendar)
        XCTAssertEqual(ymd(range.lowerBound).year, 2026)
        XCTAssertEqual(ymd(range.lowerBound).month, 1)
        XCTAssertEqual(ymd(range.lowerBound).day, 1)
        XCTAssertEqual(ymd(range.upperBound).month, 12)
    }

    func testLastYear() {
        let range = StatsPeriod.lastYear.range(now: now, settings: mondayStart, calendar: calendar)
        XCTAssertEqual(ymd(range.lowerBound).year, 2025)
    }

    // MARK: - All time

    /// "All time" spans exactly the range the data covers, not a fixed ±50 years.
    func testAllTimeSpansExactlyTheDaysTheDataCovers() {
        let bounds = date(2026, 4, 3, hour: 9)...date(2026, 7, 10, hour: 21)
        let range = StatsPeriod.allTime.range(
            now: now, settings: mondayStart, dataBounds: bounds, calendar: calendar
        )

        XCTAssertEqual(ymd(range.lowerBound).month, 4)
        XCTAssertEqual(ymd(range.lowerBound).day, 3)
        XCTAssertEqual(calendar.component(.hour, from: range.lowerBound), 0, "the period starts at the start of the day")
        XCTAssertEqual(ymd(range.upperBound).day, 10)
        XCTAssertEqual(days(in: range), 99, "April 3 – July 10 inclusive")
    }

    /// The range feeds the transaction query (`date <= upperBound`), so the last
    /// day must be included whole — otherwise anything after midnight of the most
    /// recent day silently drops out of the stats.
    func testAllTimeIncludesTheWholeLastDay() {
        let lastMoment = date(2026, 7, 10, hour: 23)
        let bounds = date(2026, 4, 3, hour: 9)...lastMoment
        let range = StatsPeriod.allTime.range(
            now: now, settings: mondayStart, dataBounds: bounds, calendar: calendar
        )

        XCTAssertTrue(range.contains(lastMoment), "an evening expense on the last day is inside the period")
    }

    /// An empty database is no reason to draw a century of nothing: one day, one bar.
    func testAllTimeWithoutDataIsASingleDay() {
        let range = StatsPeriod.allTime.range(now: now, settings: mondayStart, calendar: calendar)

        XCTAssertEqual(days(in: range), 1, "with no data \"all time\" is exactly one day")
        XCTAssertEqual(ymd(range.lowerBound).day, 15)
        XCTAssertTrue(range.contains(now))
    }

    /// A transaction can be dated into the future — one such row must not stretch
    /// the period years ahead.
    func testAllTimeClampsDataDatedInTheFuture() {
        let bounds = date(2026, 7, 1, hour: 8)...date(2027, 3, 20, hour: 8)
        let range = StatsPeriod.allTime.range(
            now: now, settings: mondayStart, dataBounds: bounds, calendar: calendar
        )

        XCTAssertEqual(ymd(range.upperBound).month, 7)
        XCTAssertEqual(ymd(range.upperBound).day, 15, "the upper bound is clamped to today")
        XCTAssertEqual(days(in: range), 15, "July 1–15")
        XCTAssertTrue(range.contains(now))
    }

    /// Data entirely in the future would flip the bounds, and a reversed
    /// `ClosedRange` is a crash, not an empty screen.
    func testAllTimeWithOnlyFutureDataStaysValid() {
        let bounds = date(2026, 9, 1, hour: 8)...date(2026, 9, 20, hour: 8)
        let range = StatsPeriod.allTime.range(
            now: now, settings: mondayStart, dataBounds: bounds, calendar: calendar
        )

        XCTAssertLessThan(range.lowerBound, range.upperBound, "the bounds must not flip")
        XCTAssertEqual(days(in: range), 1)
        XCTAssertEqual(ymd(range.lowerBound).day, 15)
    }

    /// "All time" has no neighbouring period, so neither the arrows nor the
    /// previous-period comparison work for it — keep that pinned.
    func testAllTimeIsNotShiftableAndHasNoPreviousRange() {
        let bounds = date(2026, 5, 1, hour: 8)...date(2026, 7, 10, hour: 8)

        XCTAssertFalse(StatsPeriod.allTime.isShiftable)
        XCTAssertNil(StatsPeriod.allTime.previousRange(now: now, settings: mondayStart, calendar: calendar))
        XCTAssertEqual(
            StatsPeriod.allTime.range(
                offset: -3, now: now, settings: mondayStart, dataBounds: bounds, calendar: calendar
            ),
            StatsPeriod.allTime.range(
                offset: 0, now: now, settings: mondayStart, dataBounds: bounds, calendar: calendar
            ),
            "an offset must not move \"all time\""
        )
    }

    /// Every other period is calendar-defined: data bounds are noise for them.
    func testDataBoundsChangeNothingOutsideAllTime() {
        let bounds = date(2020, 1, 1, hour: 8)...date(2026, 7, 10, hour: 8)
        var presets = StatsPeriod.allCases.filter { $0 != .allTime }
        presets.append(.month(year: 2026, month: 3))
        presets.append(.custom(date(2026, 7, 1, hour: 8)...date(2026, 7, 5, hour: 20)))

        for preset in presets {
            XCTAssertEqual(
                preset.range(now: now, settings: mondayStart, dataBounds: bounds, calendar: calendar),
                preset.range(now: now, settings: mondayStart, calendar: calendar),
                "\(preset.id): data bounds must not affect a calendar period"
            )
        }
    }

    // MARK: - Custom

    func testCustomNormalisesToFullDays() {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 7; comps.day = 10; comps.hour = 18
        comps.timeZone = TimeZone(identifier: "Europe/Warsaw")
        let from = calendar.date(from: comps)!
        comps.day = 12; comps.hour = 3
        let to = calendar.date(from: comps)!

        let range = StatsPeriod.custom(from...to).range(now: now, settings: mondayStart, calendar: calendar)
        XCTAssertEqual(days(in: range), 3, "10, 11, 12 — whole")
        XCTAssertEqual(calendar.component(.hour, from: range.lowerBound), 0)
    }

    func testCustomIgnoresOffset() {
        let from = calendar.date(byAdding: .day, value: -5, to: now)!
        let to = now
        let period = StatsPeriod.custom(from...to)
        XCTAssertEqual(
            period.range(offset: -3, now: now, settings: mondayStart, calendar: calendar),
            period.range(offset: 0, now: now, settings: mondayStart, calendar: calendar)
        )
    }

    func testPreviousRangeForPreset() {
        let previous = StatsPeriod.thisMonth.previousRange(now: now, settings: mondayStart, calendar: calendar)
        XCTAssertEqual(ymd(previous!.lowerBound).month, 6)
    }

    func testPreviousRangeForCustomShiftsByOwnLength() {
        let from = calendar.date(byAdding: .day, value: -4, to: now)!
        let period = StatsPeriod.custom(from...now)
        let previous = period.previousRange(now: now, settings: mondayStart, calendar: calendar)
        XCTAssertNotNil(previous)
        XCTAssertEqual(days(in: previous!), 5)
        XCTAssertLessThan(previous!.upperBound, calendar.startOfDay(for: from))
    }

    func testPreviousRangeNilForAllTime() {
        XCTAssertNil(StatsPeriod.allTime.previousRange(now: now, settings: mondayStart, calendar: calendar))
    }

    func testTitles() {
        XCTAssertEqual(StatsPeriod.today.title(now: now, settings: mondayStart, calendar: calendar), "Today")
        XCTAssertEqual(StatsPeriod.yesterday.title(now: now, settings: mondayStart, calendar: calendar), "Yesterday")
        XCTAssertEqual(StatsPeriod.allTime.title(now: now, settings: mondayStart, calendar: calendar), "All time")
        XCTAssertEqual(StatsPeriod.thisYear.title(now: now, settings: mondayStart, calendar: calendar), "2026")
        XCTAssertTrue(
            StatsPeriod.thisMonth.title(now: now, settings: mondayStart, calendar: calendar).contains("2026")
        )
        XCTAssertTrue(
            StatsPeriod.last7Days.title(now: now, settings: mondayStart, calendar: calendar).contains("—")
        )
    }

    func testShiftedDayTitleShowsDate() {
        let title = StatsPeriod.today.title(offset: -2, now: now, settings: mondayStart, calendar: calendar)
        XCTAssertNotEqual(title, "Today")
        XCTAssertTrue(title.contains("13"))
    }

    func testShiftability() {
        XCTAssertTrue(StatsPeriod.thisMonth.isShiftable)
        XCTAssertFalse(StatsPeriod.allTime.isShiftable)
        XCTAssertFalse(StatsPeriod.custom(now...now).isShiftable)
    }

    func testAllPresetsProduceNonEmptyRanges() {
        for preset in StatsPeriod.allCases {
            let range = preset.range(now: now, settings: mondayStart, calendar: calendar)
            XCTAssertLessThan(range.lowerBound, range.upperBound, "empty range for \(preset.listTitle)")
        }
    }

    func testRangeIncludesFractionalSecondsNearEndOfDay() {
        let todayRange = StatsPeriod.today.range(now: now, settings: mondayStart, calendar: calendar)
        let startOfDay = calendar.startOfDay(for: now)
        // 23:59:59.900
        let lateNight = startOfDay.addingTimeInterval(86399.9)
        XCTAssertTrue(todayRange.contains(lateNight), "Today range must contain late-night timestamps with fractional seconds")
    }

    func testPreviousRangeAcrossDSTTransition() {
        var octComps = DateComponents()
        octComps.year = 2026; octComps.month = 10; octComps.day = 27; octComps.hour = 12
        octComps.timeZone = TimeZone(identifier: "Europe/Warsaw")
        let octNow = calendar.date(from: octComps)!

        let customRange = calendar.date(byAdding: .day, value: -3, to: octNow)!...octNow
        let period = StatsPeriod.custom(customRange)
        let prev = period.previousRange(now: octNow, settings: mondayStart, calendar: calendar)

        XCTAssertNotNil(prev)
        XCTAssertEqual(days(in: prev!), 4)
        XCTAssertEqual(calendar.component(.hour, from: prev!.lowerBound), 0)
        XCTAssertEqual(calendar.component(.minute, from: prev!.lowerBound), 0)
    }
}
