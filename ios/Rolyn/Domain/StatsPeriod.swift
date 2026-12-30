import Foundation

struct PeriodSettings: Hashable, Sendable {
    var firstWeekday: Int
    var startDayOfMonth: Int

    static let `default` = PeriodSettings(firstWeekday: 2, startDayOfMonth: 1)

    func calendar(base: Calendar = .current) -> Calendar {
        var calendar = base
        calendar.firstWeekday = firstWeekday
        return calendar
    }
}

enum StatsPeriod: Hashable, Sendable, Identifiable, CaseIterable {
    case today
    case yesterday
    case thisWeek
    case last7Days
    case last30Days
    case thisMonth
    case lastMonth
    case last3Months
    case last6Months
    case last12Months
    case thisQuarter
    case thisYear
    case lastYear
    case allTime
    case month(year: Int, month: Int)
    case custom(ClosedRange<Date>)

    static var allCases: [StatsPeriod] {
        [.today, .yesterday, .thisWeek, .last7Days, .last30Days,
         .thisMonth, .lastMonth, .last3Months, .last6Months, .last12Months,
         .thisQuarter, .thisYear, .lastYear, .allTime]
    }

    var id: String {
        switch self {
        case .today: "today"
        case .yesterday: "yesterday"
        case .thisWeek: "thisWeek"
        case .last7Days: "last7Days"
        case .last30Days: "last30Days"
        case .thisMonth: "thisMonth"
        case .lastMonth: "lastMonth"
        case .last3Months: "last3Months"
        case .last6Months: "last6Months"
        case .last12Months: "last12Months"
        case .thisQuarter: "thisQuarter"
        case .thisYear: "thisYear"
        case .lastYear: "lastYear"
        case .allTime: "allTime"
        case .month(let year, let month): "month-\(year)-\(month)"
        case .custom(let range): "custom-\(range.lowerBound.timeIntervalSince1970)-\(range.upperBound.timeIntervalSince1970)"
        }
    }

    var listTitle: String {
        switch self {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .thisWeek: "This week"
        case .last7Days: "Last 7 days"
        case .last30Days: "Last 30 days"
        case .thisMonth: "This month"
        case .lastMonth: "Previous month"
        case .last3Months: "3 months"
        case .last6Months: "6 months"
        case .last12Months: "12 months"
        case .thisQuarter: "This quarter"
        case .thisYear: "This year"
        case .lastYear: "Last year"
        case .allTime: "All time"
        case .month: "Month"
        case .custom: "Custom"
        }
    }

    var isShiftable: Bool {
        switch self {
        case .custom, .allTime: false
        default: true
        }
    }

    /// `dataBounds` is the span the stored data actually occupies. Only
    /// `.allTime` reads it — every other case is defined by the calendar alone,
    /// so passing bounds to them changes nothing.
    func range(
        offset: Int = 0,
        now: Date,
        settings: PeriodSettings = .default,
        dataBounds: ClosedRange<Date>? = nil,
        calendar base: Calendar = .current
    ) -> ClosedRange<Date> {
        let calendar = settings.calendar(base: base)
        let today = calendar.startOfDay(for: now)

        switch self {
        case .today:
            return dayRange(shiftDays: offset, from: today, calendar: calendar)

        case .yesterday:
            return dayRange(shiftDays: offset - 1, from: today, calendar: calendar)

        case .thisWeek:
            let start = calendar.date(
                from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: today)
            ) ?? today
            let shifted = calendar.date(byAdding: .weekOfYear, value: offset, to: start) ?? start
            return span(from: shifted, days: 7, calendar: calendar)

        case .last7Days:
            return rollingRange(days: 7, offset: offset, today: today, calendar: calendar)

        case .last30Days:
            return rollingRange(days: 30, offset: offset, today: today, calendar: calendar)

        case .thisMonth:
            return monthRange(shiftMonths: offset, from: today, settings: settings, calendar: calendar)

        case .lastMonth:
            return monthRange(shiftMonths: offset - 1, from: today, settings: settings, calendar: calendar)

        case .last3Months:
            return rollingMonths(3, offset: offset, today: today, settings: settings, calendar: calendar)

        case .last6Months:
            return rollingMonths(6, offset: offset, today: today, settings: settings, calendar: calendar)

        case .last12Months:
            return rollingMonths(12, offset: offset, today: today, settings: settings, calendar: calendar)

        case .thisQuarter:
            return quarterRange(shiftQuarters: offset, from: today, calendar: calendar)

        case .thisYear:
            return yearRange(shiftYears: offset, from: today, calendar: calendar)

        case .lastYear:
            return yearRange(shiftYears: offset - 1, from: today, calendar: calendar)

        case .allTime:
            return allTimeRange(bounds: dataBounds, today: today, calendar: calendar)

        case .month(let year, let month):
            var components = DateComponents()
            components.year = year
            components.month = month
            components.day = 1
            let firstOfMonth = calendar.date(from: components) ?? today
            let shifted = calendar.date(byAdding: .month, value: offset, to: firstOfMonth) ?? firstOfMonth
            let anchor = Self.clampedDay(settings.startDayOfMonth, inMonthOf: shifted, calendar: calendar)
            return monthSpan(
                startingAt: anchor,
                startDay: settings.startDayOfMonth,
                calendar: calendar
            )

        case .custom(let range):
            return calendar.startOfDay(for: range.lowerBound)...endOfDay(range.upperBound, calendar: calendar)
        }
    }

    func previousRange(
        offset: Int = 0,
        now: Date,
        settings: PeriodSettings = .default,
        calendar base: Calendar = .current
    ) -> ClosedRange<Date>? {
        let calendar = settings.calendar(base: base)
        switch self {
        case .allTime:
            return nil
        case .custom(let range):
            let start = calendar.startOfDay(for: range.lowerBound)
            let endDay = calendar.startOfDay(for: range.upperBound)
            let days = max(1, (calendar.dateComponents([.day], from: start, to: endDay).day ?? 0) + 1)
            let prevStart = calendar.date(byAdding: .day, value: -days, to: start) ?? start
            let prevEnd = calendar.date(byAdding: .day, value: -1, to: start) ?? start
            return prevStart...endOfDay(prevEnd, calendar: calendar)
        default:
            return self.range(offset: offset - 1, now: now, settings: settings, calendar: base)
        }
    }

    func title(
        offset: Int = 0,
        now: Date,
        settings: PeriodSettings = .default,
        calendar base: Calendar = .current
    ) -> String {
        let range = self.range(offset: offset, now: now, settings: settings, calendar: base)

        switch self {
        case .allTime:
            return "All time"

        case .today where offset == 0:
            return "Today"

        case .yesterday where offset == 0:
            return "Yesterday"

        case .today, .yesterday:
            return Self.format(range.lowerBound, "d MMM yyyy", calendar: base)

        case .thisMonth, .lastMonth, .month:
            if settings.startDayOfMonth == 1 {
                return Self.format(range.lowerBound, "LLLL yyyy", calendar: base).capitalized
            }
            return shortRangeTitle(range, calendar: base)

        case .thisQuarter:
            return "Q" + Self.format(range.lowerBound, "Q yyyy", calendar: base)

        case .thisYear, .lastYear:
            return Self.format(range.lowerBound, "yyyy", calendar: base)

        default:
            return shortRangeTitle(range, calendar: base)
        }
    }

    // MARK: - Private

    private func shortRangeTitle(_ range: ClosedRange<Date>, calendar: Calendar) -> String {
        let start = Self.format(range.lowerBound, "dd.MM", calendar: calendar)
        let end = Self.format(range.upperBound, "dd.MM", calendar: calendar)
        return "\(start)—\(end)"
    }

    private func dayRange(shiftDays: Int, from today: Date, calendar: Calendar) -> ClosedRange<Date> {
        let start = calendar.date(byAdding: .day, value: shiftDays, to: today) ?? today
        return span(from: start, days: 1, calendar: calendar)
    }

    /// "All time" means the time the data covers, nothing more: a fixed ±50 years
    /// gave the chart 36 525 empty buckets and an average of zero. Without data
    /// the period collapses to a single day — one empty bar, not a century of them.
    private func allTimeRange(
        bounds: ClosedRange<Date>?, today: Date, calendar: Calendar
    ) -> ClosedRange<Date> {
        guard let bounds else { return span(from: today, days: 1, calendar: calendar) }
        // A future-dated transaction must not stretch the period past today, and
        // data that lies entirely ahead must not invert the range.
        let lastDay = min(calendar.startOfDay(for: bounds.upperBound), today)
        let firstDay = min(calendar.startOfDay(for: bounds.lowerBound), lastDay)
        return firstDay...endOfDay(lastDay, calendar: calendar)
    }

    private func rollingRange(days: Int, offset: Int, today: Date, calendar: Calendar) -> ClosedRange<Date> {
        let end = calendar.date(byAdding: .day, value: offset * days, to: today) ?? today
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: end) ?? end
        return calendar.startOfDay(for: start)...endOfDay(end, calendar: calendar)
    }

    private func rollingMonths(
        _ months: Int, offset: Int, today: Date, settings: PeriodSettings, calendar: Calendar
    ) -> ClosedRange<Date> {
        let currentStart = monthStart(containing: today, settings: settings, calendar: calendar)
        let shifted = shiftedMonthBoundary(
            from: currentStart, by: offset * months,
            startDay: settings.startDayOfMonth, calendar: calendar
        )
        let start = shiftedMonthBoundary(
            from: shifted, by: -(months - 1),
            startDay: settings.startDayOfMonth, calendar: calendar
        )
        let nextStart = shiftedMonthBoundary(
            from: shifted, by: 1,
            startDay: settings.startDayOfMonth, calendar: calendar
        )
        return start...endOfInterval(before: nextStart)
    }

    private func monthRange(
        shiftMonths: Int, from today: Date, settings: PeriodSettings, calendar: Calendar
    ) -> ClosedRange<Date> {
        let currentStart = monthStart(containing: today, settings: settings, calendar: calendar)
        let shifted = shiftedMonthBoundary(
            from: currentStart, by: shiftMonths,
            startDay: settings.startDayOfMonth, calendar: calendar
        )
        return monthSpan(
            startingAt: shifted,
            startDay: settings.startDayOfMonth,
            calendar: calendar
        )
    }

    private func monthSpan(
        startingAt start: Date, startDay: Int, calendar: Calendar
    ) -> ClosedRange<Date> {
        // Adding one month to a clamped boundary is not equivalent to finding
        // the next boundary. 31 Jan + 1 month is 28 Feb, and 28 Feb + 1 month
        // is 28 Mar; that used to leave 28–30 March outside every period.
        let nextStart = shiftedMonthBoundary(
            from: start, by: 1, startDay: startDay, calendar: calendar
        )
        return start...endOfInterval(before: nextStart)
    }

    private func shiftedMonthBoundary(
        from boundary: Date, by monthOffset: Int, startDay: Int, calendar: Calendar
    ) -> Date {
        var components = calendar.dateComponents([.year, .month], from: boundary)
        components.day = 1
        let first = calendar.date(from: components) ?? boundary
        let targetMonth = calendar.date(byAdding: .month, value: monthOffset, to: first) ?? first
        return Self.clampedDay(startDay, inMonthOf: targetMonth, calendar: calendar)
    }

    private func monthStart(containing date: Date, settings: PeriodSettings, calendar: Calendar) -> Date {
        let candidate = Self.clampedDay(settings.startDayOfMonth, inMonthOf: date, calendar: calendar)
        if candidate <= date { return calendar.startOfDay(for: candidate) }
        let previousMonth = calendar.date(byAdding: .month, value: -1, to: candidate) ?? candidate
        return calendar.startOfDay(
            for: Self.clampedDay(settings.startDayOfMonth, inMonthOf: previousMonth, calendar: calendar)
        )
    }

    private static func clampedDay(_ day: Int, inMonthOf date: Date, calendar: Calendar) -> Date {
        var components = calendar.dateComponents([.year, .month], from: date)
        components.day = 1
        guard let firstOfMonth = calendar.date(from: components),
              let range = calendar.range(of: .day, in: .month, for: firstOfMonth) else {
            return date
        }
        components.day = min(day, range.count)
        return calendar.startOfDay(for: calendar.date(from: components) ?? firstOfMonth)
    }

    private func quarterRange(shiftQuarters: Int, from today: Date, calendar: Calendar) -> ClosedRange<Date> {
        var components = calendar.dateComponents([.year, .month], from: today)
        components.month = ((components.month ?? 1) - 1) / 3 * 3 + 1
        let start = calendar.date(from: components) ?? today
        let shifted = calendar.date(byAdding: .month, value: shiftQuarters * 3, to: start) ?? start
        let nextStart = calendar.date(byAdding: .month, value: 3, to: shifted) ?? shifted
        return shifted...endOfInterval(before: nextStart)
    }

    private func yearRange(shiftYears: Int, from today: Date, calendar: Calendar) -> ClosedRange<Date> {
        let start = calendar.date(from: calendar.dateComponents([.year], from: today)) ?? today
        let shifted = calendar.date(byAdding: .year, value: shiftYears, to: start) ?? start
        let nextStart = calendar.date(byAdding: .year, value: 1, to: shifted) ?? shifted
        return shifted...endOfInterval(before: nextStart)
    }

    private func span(from start: Date, days: Int, calendar: Calendar) -> ClosedRange<Date> {
        let nextStart = calendar.date(byAdding: .day, value: days, to: start) ?? start
        return start...endOfInterval(before: nextStart)
    }

    private func endOfInterval(before nextStart: Date) -> Date {
        nextStart.addingTimeInterval(-0.001)
    }

    private func endOfDay(_ date: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: date)
        let nextStart = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return endOfInterval(before: nextStart)
    }

    /// Titles must be read in the same calendar and time zone that built the
    /// range. A formatter on the device time zone labels "this year" in Warsaw
    /// as the previous year when the device is in UTC, because the range starts
    /// at 23:00 on 31 December there.
    private static func format(_ date: Date, _ pattern: String, calendar: Calendar) -> String {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        let key = "\(pattern)|\(calendar.identifier)|\(calendar.timeZone.identifier)|\(calendar.locale?.identifier ?? "")"
        if let cached = formatters[key] { return cached.string(from: date) }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        if let locale = calendar.locale { formatter.locale = locale }
        formatter.dateFormat = pattern
        formatters[key] = formatter
        return formatter.string(from: date)
    }

    private static let formatterLock = NSLock()
    nonisolated(unsafe) private static var formatters: [String: DateFormatter] = [:]
}
