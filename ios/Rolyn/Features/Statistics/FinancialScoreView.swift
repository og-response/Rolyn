import SwiftUI

struct FinancialScoreView: View {
    @State private var model: FinancialScoreViewModel
    @State private var shownTotal = 0.0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let deps: AppDependencies

    init(deps: AppDependencies) {
        self.deps = deps
        _model = State(initialValue: FinancialScoreViewModel(deps: deps))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(spacing: 24) {
                        if let score = model.score {
                            Text(model.period).foregroundStyle(DS.Colors.textSecondary)
                            ZStack {
                                Circle().trim(from: 0, to: 0.75)
                                    .stroke(DS.Colors.leafSoft, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                                Circle().trim(from: 0, to: shownTotal / 100 * 0.75)
                                    .stroke(DS.Colors.leaf, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                                VStack {
                                    Text(score.total.map(String.init) ?? "—").font(DS.Font.system(size: 56, weight: .bold, design: .rounded)).monospacedDigit()
                                    Text("out of 100").foregroundStyle(DS.Colors.textSecondary)
                                }.rotationEffect(.degrees(-135))
                            }
                            .rotationEffect(.degrees(135))
                            .frame(width: 220, height: 220)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Financial score: \(score.total.map(String.init) ?? "unavailable") out of 100")
                            Text(score.title).font(DS.Font.system(size: 22, weight: .bold))
                            Text(score.total == nil
                                 ? "Log a week of operations or set a budget to get a score."
                                 : "Scored only on what Rolyn can measure, out of 100.")
                                .font(DS.Font.system(size: 15)).foregroundStyle(DS.Colors.textSecondary).multilineTextAlignment(.center)
                            DSCard {
                                VStack(alignment: .leading, spacing: 22) {
                                    // Bill payments aren't tracked yet.
                                    ForEach(score.factors.filter { $0.id != "bills" }) { factor in
                                        VStack(alignment: .leading, spacing: 8) {
                                            HStack {
                                                Text(factor.title).font(DS.Font.system(size: 16.5, weight: .semibold))
                                                Spacer()
                                                Text(factor.points.map { "\($0)/\(factor.maximum)" } ?? "—")
                                            }
                                            ProgressView(value: factor.ratio).tint(DS.Colors.leaf)
                                            Text(factor.status).font(DS.Font.system(size: 15, weight: .medium))
                                            Text(factor.explanation).font(DS.Font.system(size: 13)).foregroundStyle(DS.Colors.textSecondary)
                                        }
                                    }
                                }.padding(20)
                            }
                            DSCard {
                                VStack(alignment: .leading, spacing: 14) {
                                    Text("Summary").font(DS.Font.system(size: 16.5, weight: .semibold))
                                    LabeledContent("Spent", value: model.spent)
                                    LabeledContent("Budget left", value: model.remaining)
                                    Text("Budget totals cover budgeted categories only.").font(DS.Font.system(size: 13))
                                }.padding(20)
                            }
                            Text(model.scopeText).font(DS.Font.system(size: 13)).foregroundStyle(DS.Colors.textSecondary)
                            Text("Updates as the month goes on. A personal indicator, not a credit score.")
                                .font(DS.Font.system(size: 13)).foregroundStyle(DS.Colors.textSecondary).multilineTextAlignment(.center)
                        } else if let error = model.error {
                            Text(error)
                            Button("Retry") { Task { await model.load() } }
                        } else { ProgressView("Loading financial score") }
                    }.padding(DS.Spacing.margin)
                }
            }
            .foregroundStyle(DS.Colors.textPrimary)
            .navigationTitle("Financial Score")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: deps.dataRevision) { await model.load() }
            .onChange(of: model.score?.total, initial: true) { _, total in
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.9).delay(0.15)) {
                    shownTotal = Double(total ?? 0)
                }
            }
        }
    }
}
