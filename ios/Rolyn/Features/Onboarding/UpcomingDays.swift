import SwiftUI

struct UpcomingDays: View {
    let now: Date
    let firstWeekday: Int
    @Binding var day: Int?

    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    var body: some View {
        let weeks = Self.weeks(now: now, calendar: calendar)
        VStack(spacing: DS.Spacing.xs) {
            HStack(spacing: 0) {
                ForEach(weeks.first ?? [], id: \.self) { date in
                    Text(date, format: .dateTime.weekday(.short))
                        .font(DS.Font.role(.tag))
                        .foregroundStyle(DS.Colors.textTertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            ForEach(weeks, id: \.first) { week in
                HStack(spacing: 0) {
                    ForEach(week, id: \.self) { cell($0) }
                }
            }
        }
        .padding(DS.Spacing.s)
        .dsSurfaceCard()
    }

    static func weeks(now: Date, calendar: Calendar) -> [[Date]] {
        let today = calendar.startOfDay(for: now)
        guard let week = calendar.dateInterval(of: .weekOfYear, for: today)?.start else { return [] }
        let end = lastDay(from: today, calendar: calendar)
        var result: [[Date]] = []
        var start = week
        while start <= end {
            result.append((0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) })
            guard let next = calendar.date(byAdding: .day, value: 7, to: start), next > start else { break }
            start = next
        }
        return result
    }

    static func lastDay(from today: Date, calendar: Calendar) -> Date {
        let month = calendar.date(byAdding: .month, value: 1, to: today) ?? today
        guard calendar.component(.day, from: month) == calendar.component(.day, from: today) else { return month }
        return calendar.date(byAdding: .day, value: -1, to: month) ?? today
    }

    @ViewBuilder
    private func cell(_ date: Date) -> some View {
        let today = calendar.startOfDay(for: now)
        let number = calendar.component(.day, from: date)
        let isOpen = date >= today && date <= Self.lastDay(from: today, calendar: calendar)
        let isChosen = isOpen && number == day
        Button {
            HapticsEngine.shared.keyTap()
            day = number
        } label: {
            VStack(spacing: 0) {
                if let mark = mark(date, number: number, today: today) {
                    Text(mark)
                        .font(DS.Font.role(.tag))
                        .foregroundStyle(isChosen ? DS.Colors.onForest : DS.Colors.accent)
                }
                Text("\(number)")
                    .font(DS.Font.role(.amount))
                    .foregroundStyle(isChosen ? DS.Colors.onForest : isOpen ? DS.Colors.textPrimary : DS.Colors.textDisabled)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .frame(height: DS.Size.iconButton)
            .background {
                if isChosen {
                    RoundedRectangle(cornerRadius: DS.Radius.key, style: .continuous).fill(DS.Colors.forest)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPressable)
        .disabled(!isOpen)
        .accessibilityHidden(!isOpen)
        .accessibilityLabel(Text(date, format: .dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityValue(date == today ? "Today" : "")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("day.\(number)")
    }

    private func mark(_ date: Date, number: Int, today: Date) -> String? {
        if date == today { return "Today" }
        return number == 1 && date > today ? Formatters.shortMonth(date) : nil
    }
}
