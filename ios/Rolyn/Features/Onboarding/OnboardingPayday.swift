import SwiftUI

struct OnboardingPayday: View {
    @Bindable var model: OnboardingModel

    var body: some View {
        OnboardingPage {
            OnboardingQuestion(title: "When do you get paid next?", detail: detail)
            UpcomingDays(now: model.now, firstWeekday: model.settings.firstWeekday, day: $model.draft.paydayDay)
        } actions: {
            OnboardingContinue(model: model)
        }
    }

    private var detail: String {
        if let day = model.draft.paydayDay, day > 28 {
            return "Budgets and statistics will count from day \(day), or from the last day of a shorter month."
        }
        return "Budgets and statistics will count from that day."
    }
}
