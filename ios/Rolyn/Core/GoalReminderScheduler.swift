import Foundation
import UserNotifications

@MainActor
enum GoalReminderScheduler {
    private static let prefix = "goal."

    static func refresh(deps: AppDependencies) async {
        guard deps.isStoreReady, let goals = try? await deps.goals.goals(workspaceId: nil) else { return }
        let center = UNUserNotificationCenter.current()
        let ours = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: ours)
        let planned = goals.compactMap { request(for: $0, now: deps.clock.now, calendar: .current) }
        guard !planned.isEmpty else { return }
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        for request in planned { try? await center.add(request) }
    }

    static func request(for goal: SavingsGoal, now: Date, calendar: Calendar) -> UNNotificationRequest? {
        guard let day = goal.reminderDay, !goal.isReached else { return nil }
        let content = UNMutableNotificationContent()
        content.title = goal.name
        content.body = goal.monthlyMinor(now: now, calendar: calendar).map {
            "Set aside \(Formatters.money(minor: $0, currency: goal.target.currency)) this month."
        } ?? "\(Formatters.money(minor: goal.remainingMinor, currency: goal.target.currency)) to go."
        content.sound = .default
        return UNNotificationRequest(
            identifier: prefix + goal.id.uuidString,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: DateComponents(day: day, hour: 9), repeats: true)
        )
    }
}
