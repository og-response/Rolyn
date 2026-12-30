import SwiftUI

struct TimeFramesView: View {
    @State private var settings = AppSettings.shared
    /// Identifies the weekday chips' glass thumb so the Sunday/Monday selection
    /// morphs between the two chips instead of cross-fading.
    @Namespace private var weekdayNamespace

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    startOfWeekSection
                    startOfMonthSection
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Time Frames")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var startOfWeekSection: some View {
        section(title: "Start of Week") {
            DSGlassGroup(spacing: 14) {
                HStack(spacing: 10) {
                    weekdayChip(title: "Sunday", value: 1)
                    weekdayChip(title: "Monday", value: 2)
                }
            }
        }
    }

    private func weekdayChip(title: String, value: Int) -> some View {
        let isSelected = settings.firstWeekday == value
        return Button {
            settings.firstWeekday = value
            HapticsEngine.shared.keyTap()
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .font(DS.Font.system(size: 16, weight: .semibold))
                    .foregroundStyle(isSelected ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(DS.Font.system(size: 13, weight: .bold))
                        .foregroundStyle(DS.Colors.accent)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .contentShape(Capsule())
            .dsGlassCapsuleID(
                value,
                in: weekdayNamespace,
                active: isSelected,
                tint: DS.Colors.leafSoft
            )
        }
        .buttonStyle(.plain)
        .animation(DS.Motion.snappy, value: isSelected)
    }

    private var startOfMonthSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            section(title: "Start of Month") {
                VStack(spacing: 14) {
                    GlassNumberStrip(
                        range: 1...31,
                        selection: Binding(
                            get: { settings.startDayOfMonth },
                            set: { settings.startDayOfMonth = $0 }
                        ),
                        caption: Self.dayCaption
                    )
                    .padding(.vertical, 16)
                }
                .frame(maxWidth: .infinity)
                .dsSurfaceCard(cornerRadius: DS.Radius.card)
            }

            Text("Affects how monthly periods are calculated in statistics.")
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textTertiary)
                .padding(.horizontal, 4)
        }
    }

    private static func dayCaption(_ day: Int) -> String {
        let ordinal = Self.ordinal(day)
        if day >= 29 {
            return "\(ordinal) of month · shorter months use their last day"
        }
        return "Month starts on the \(ordinal)"
    }

    @ViewBuilder
    private func section(title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(DS.Font.system(size: 15))
                .foregroundStyle(DS.Colors.textSecondary)
                .padding(.horizontal, 4)
            content()
        }
    }

    private static func ordinal(_ value: Int) -> String {
        switch value % 100 {
        case 11, 12, 13: return "\(value)th"
        default: break
        }
        switch value % 10 {
        case 1: return "\(value)st"
        case 2: return "\(value)nd"
        case 3: return "\(value)rd"
        default: return "\(value)th"
        }
    }
}
