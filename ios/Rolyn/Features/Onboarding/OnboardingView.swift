import SwiftUI

struct OnboardingView: View {
    let onFinish: () -> Void

    @State private var model: OnboardingModel
    @State private var topInset = DS.Spacing.s
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(isReplay: Bool = false, onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        _model = State(initialValue: OnboardingModel(isReplay: isReplay))
    }

    var body: some View {
        let preview = model.preview
        ZStack {
            AmbientLight(color: isShort(preview) ? DS.Colors.spent : DS.Colors.accent)
                .animation(DS.Motion.appear, value: isShort(preview))
            VStack(spacing: 0) {
                if model.step != .welcome {
                    OnboardingHeader(model: model)
                }
                if showsFigure, let card = figure(preview) {
                    FreeToSpendFigure(card: card)
                        .padding(.top, DS.Spacing.l)
                        .animation(reduceMotion ? nil : DS.Motion.spring, value: card)
                        .transition(.opacity)
                        .accessibilityIdentifier("onboarding.freeToSpend")
                }
                step(preview)
                    .id(model.step)
                    .transition(stepTransition)
                    .frame(maxHeight: .infinity)
            }
            .padding(.top, max(0, DS.Spacing.s - topInset))
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
        .animation(reduceMotion ? DS.Motion.appear : DS.Motion.spring, value: model.step)
        .task {
            model.settings.applyAppearanceToWindows()
            await model.checkRecords()
        }
        .alert("Couldn't save your answers", isPresented: $model.saveFailed) {
            Button("Try again") { Task { await model.save() } }
            Button("Edit amount") { model.editBalance() }
            Button("Skip", role: .cancel) { model.leaveUnsaved() }
        } message: {
            Text("Check the amount, or skip and set it later on Home.")
        }
    }

    @ViewBuilder
    private func step(_ preview: OnboardingPreview?) -> some View {
        switch model.step {
        case .welcome: OnboardingWelcome(model: model, onOpen: finish)
        case .balance: OnboardingBalance(model: model)
        case .payday: OnboardingPayday(model: model)
        case .bills: OnboardingBills(model: model, monthEnd: preview?.monthEnd)
        case .ready: OnboardingReady(model: model, onOpen: finish)
        }
    }

    private var showsFigure: Bool {
        switch model.step {
        case .welcome, .balance: false
        case .payday, .bills: true
        case .ready: model.draft.isSaved
        }
    }

    private func figure(_ preview: OnboardingPreview?) -> FreeToSpendCard? {
        guard var card = preview?.card else { return nil }
        if model.step == .payday, model.draft.paydayDay == nil {
            card.perDayText = nil
            card.daysText = "Until payday"
        }
        return card
    }

    private var stepTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let shift = model.movesForward ? DS.Spacing.xl : -DS.Spacing.xl
        return .asymmetric(
            insertion: .offset(x: shift).combined(with: .opacity),
            removal: .offset(x: -shift).combined(with: .opacity)
        )
    }

    private func isShort(_ preview: OnboardingPreview?) -> Bool {
        showsFigure && (preview?.card.amountMinor ?? 0) < 0
    }

    private func finish() {
        HapticsEngine.shared.action()
        model.finish()
        onFinish()
    }
}

private struct OnboardingHeader: View {
    let model: OnboardingModel

    private var index: Int? { OnboardingModel.Step.questions.firstIndex(of: model.step) }

    var body: some View {
        ZStack {
            if let index {
                progress(index)
                ControlGlassGroup(spacing: DS.Spacing.s) {
                    HStack {
                        GlassIconButton(systemName: "chevron.left", label: "Back", identifier: "onboarding.back") {
                            HapticsEngine.shared.action()
                            model.back()
                        }
                        Spacer()
                        skipButton
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: DS.Size.iconButton)
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.bottom, DS.Spacing.s)
    }

    private func progress(_ index: Int) -> some View {
        HStack(spacing: DS.Spacing.xs) {
            ForEach(OnboardingModel.Step.questions.indices, id: \.self) { step in
                Capsule()
                    .fill(step <= index ? DS.Colors.accent : DS.Colors.textPrimary.opacity(0.14))
                    .frame(width: DS.Spacing.l, height: DS.Spacing.xs)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Question \(index + 1) of \(OnboardingModel.Step.questions.count)")
    }

    private var skipButton: some View {
        Button {
            HapticsEngine.shared.action()
            Task { await model.skip() }
        } label: {
            Text("Skip")
                .font(DS.Font.role(.label))
                .foregroundStyle(DS.Colors.textPrimary)
                .padding(.horizontal, DS.Spacing.m)
                .frame(height: DS.Size.iconButton)
                .contentShape(Capsule())
                .dsControlGlass(in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(model.isSaving)
        .accessibilityIdentifier("onboarding.skip")
    }
}

struct OnboardingQuestion: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: DS.Spacing.s) {
            Text(title)
                .font(DS.Font.role(.question))
                .foregroundStyle(DS.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(DS.Font.role(.label).weight(.regular))
                .foregroundStyle(DS.Colors.textSecondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }
}

struct OnboardingPage<Content: View, Actions: View>: View {
    var spacing = DS.Spacing.l
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        OnboardingScroll { OnboardingColumn(spacing: spacing) { content } }
            .onboardingActions { actions }
    }
}

struct OnboardingScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView { content }
            .scrollIndicatorsFlash(onAppear: true)
            .scrollBounceBehavior(.basedOnSize)
            .dsSoftScrollEdge(.all)
    }
}

struct OnboardingColumn<Content: View>: View {
    var spacing = DS.Spacing.l
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: spacing) { content }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, DS.Spacing.l)
            .padding(.bottom, DS.Spacing.s)
            .frame(maxWidth: OnboardingLayout.width)
            .frame(maxWidth: .infinity)
    }
}

enum OnboardingLayout {
    static let width: CGFloat = 480
}

extension View {
    func onboardingActions(@ViewBuilder _ actions: () -> some View) -> some View {
        dsPinnedBar(edge: .bottom) {
            VStack(spacing: DS.Spacing.xs) { actions() }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.vertical, DS.Spacing.s)
                .frame(maxWidth: OnboardingLayout.width)
        }
    }
}

struct OnboardingContinue: View {
    let model: OnboardingModel

    var body: some View {
        Button("Continue") {
            HapticsEngine.shared.action()
            Task { await model.next() }
        }
        .buttonStyle(.dsPrimary)
        .disabled(!model.canContinue || model.isSaving)
        .keyboardShortcut(.defaultAction)
        .accessibilityIdentifier("onboarding.continue")
    }
}
