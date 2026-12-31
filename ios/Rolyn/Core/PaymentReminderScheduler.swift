import Foundation
import UserNotifications

/// Schedules one local notification per upcoming payment — subscriptions and
/// recurring rules alike — `leadDays` before the charge.
@MainActor
enum PaymentReminderScheduler {
    private static let prefix = "payment."
    private static let fireHour = 9

    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Rebuilds the schedule from current settings and persisted subscriptions.
    /// Safe to call often (app foreground, subscription edits) — it clears our
    /// own pending requests and re-adds the ones still in the future.
    static func refresh(deps: AppDependencies) async {
        let settings = AppSettings.shared
        let rules = deps.isStoreReady ? ((try? await deps.recurringRules.all()) ?? []) : []
        await apply(
            subscriptions: deps.isStoreReady ? ((try? await deps.subscriptions.subscriptionItems(workspaceId: nil)) ?? []) : [],
            recurringRules: rules,
            enabled: settings.paymentReminders,
            leadDays: settings.reminderLeadDays
        )
    }

    static func apply(
        subscriptions: [Subscription],
        recurringRules: [RecurringRule],
        enabled: Bool,
        leadDays: Int
    ) async {
        let center = UNUserNotificationCenter.current()
        let ours = await center.pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix(prefix) }
            .map(\.identifier)
        if !ours.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ours) }

        guard enabled else { return }
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }

        let now = Date()
        for subscription in subscriptions {
            guard let reminder = nextReminder(
                for: ScheduledCharge(subscription, calendar: .current), leadDays: leadDays, now: now
            ) else { continue }
            try? await center.add(request(for: subscription, reminder: reminder))
        }
        for rule in recurringRules {
            guard let reminder = nextReminder(for: ScheduledCharge(rule), leadDays: leadDays, now: now)
            else { continue }
            try? await center.add(request(for: rule, reminder: reminder))
        }
    }

    struct Reminder: Equatable {
        let charge: Date
        let fire: Date
    }

    static func nextReminder(
        for charge: ScheduledCharge,
        leadDays: Int,
        now: Date,
        calendar: Calendar = .current
    ) -> Reminder? {
        let today = calendar.startOfDay(for: now)
        return [leadDays, leadDays + 1].lazy.compactMap { offset -> Reminder? in
            guard let earliest = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            let date = charge.firstDate(from: earliest, calendar: calendar)
            return fireDate(charge: date, leadDays: leadDays, now: now, calendar: calendar)
                .map { Reminder(charge: date, fire: $0) }
        }.first
    }

    /// 9am, `leadDays` before the charge. Nil when that moment has already
    /// passed, so a stale `nextChargeDate` never schedules a notification in the
    /// past.
    static func fireDate(
        charge: Date,
        leadDays: Int,
        now: Date,
        calendar: Calendar = .current
    ) -> Date? {
        guard let shifted = calendar.date(byAdding: .day, value: -leadDays, to: charge) else { return nil }
        var components = calendar.dateComponents([.year, .month, .day], from: shifted)
        components.hour = fireHour
        guard let fire = calendar.date(from: components), fire > now else { return nil }
        return fire
    }

    private static func request(for subscription: Subscription, reminder: Reminder) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "Upcoming payment"
        content.body = "\(subscription.name) — "
            + "\(Formatters.money(minor: subscription.amount.amountMinor, currency: subscription.currency))"
            + " on \(reminder.charge.formatted(.dateTime.month().day()))"
        content.sound = .default

        let trigger = UNCalendarNotificationTrigger(
            dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fire),
            repeats: false
        )
        return UNNotificationRequest(
            identifier: "\(prefix)\(subscription.id.uuidString)",
            content: content,
            trigger: trigger
        )
    }

    private static func request(for rule: RecurringRule, reminder: Reminder) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "Upcoming payment"
        content.body = "\(rule.name) — "
            + "\(Formatters.money(minor: rule.money.magnitudeMinor, currency: rule.money.currency))"
            + " on \(reminder.charge.formatted(.dateTime.month().day()))"
        content.sound = .default

        let trigger = UNCalendarNotificationTrigger(
            dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fire),
            repeats: false
        )
        return UNNotificationRequest(
            identifier: "\(prefix)rule.\(rule.id.uuidString)",
            content: content,
            trigger: trigger
        )
    }
}
