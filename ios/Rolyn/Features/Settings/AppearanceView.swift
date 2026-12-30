import SwiftUI

struct AppearanceView: View {
    @State private var settings = AppSettings.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    themeSection
                    paletteSection
                    fontSection
                    textSizeSection
                    activityListSection
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var themeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Theme")
            HStack(spacing: 10) {
                ForEach(AppSettings.Appearance.allCases) { option in
                    themeCard(option)
                }
            }
        }
    }

    private var paletteSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Palette")
            VStack(spacing: 0) {
                ForEach(Array(DS.Theme.allCases.enumerated()), id: \.element.id) { index, theme in
                    if index > 0 {
                        DS.Colors.separator
                            .frame(height: 1)
                            .padding(.leading, Sample.rowInset + 52)
                    }
                    choiceRow(
                        title: theme.title,
                        subtitle: theme.subtitle,
                        isActive: settings.theme == theme,
                        swatch: theme.palette(dark: scheme == .dark)
                    ) {
                        settings.theme = theme
                    }
                }
            }
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
        }
    }

    private var fontSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Font")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(AppFont.allCases) { font in
                    fontCard(font)
                }
            }
        }
    }

    private var textSizeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Text size")
            VStack(spacing: 0) {
                ForEach(Array(AppSettings.TextSize.allCases.enumerated()), id: \.element.id) { index, size in
                    if index > 0 { choiceSeparator }
                    choiceRow(
                        title: size.title,
                        subtitle: size.subtitle,
                        isActive: settings.textSize == size
                    ) {
                        settings.textSize = size
                    }
                }
            }
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
        }
    }

    private enum Sample {
        static let groceryTitle = "Groceries"
        static let grocerySubtitle = "Main card"
        static let groceryAmount = "−$24.50"
        static let salaryTitle = "Salary"
        static let salarySubtitle = "Main card"
        static let salaryAmount = "+$2,400"
        static let rowInset: CGFloat = 16
    }

    private var activityListSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Recent operations")
            VStack(spacing: 0) {
                activityListPreview(settings.activityListStyle)
                    .padding(.horizontal, Sample.rowInset)
                    .padding(.top, 16)
                    .padding(.bottom, 14)
                    .animation(DS.Motion.snappy, value: settings.activityListStyle)

                ForEach(Array(AppSettings.ActivityListStyle.allCases.enumerated()), id: \.element.id) { index, style in
                    if index > 0 { choiceSeparator }
                    choiceRow(
                        title: style.title,
                        subtitle: style.subtitle,
                        isActive: settings.activityListStyle == style
                    ) {
                        settings.activityListStyle = style
                    }
                }
            }
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
        }
    }

    @ViewBuilder
    private func activityListPreview(_ style: AppSettings.ActivityListStyle) -> some View {
        switch style {
        case .bars:
            VStack(alignment: .leading, spacing: 10) {
                activityPreviewHeader(title: "Recent activity", seeAll: true)
                VStack(spacing: 8) {
                    activityPreviewCard(isIncome: false)
                    activityPreviewCard(isIncome: true)
                }
            }
        case .grouped:
            VStack(alignment: .leading, spacing: 10) {
                activityPreviewHeader(title: "Recent operations", seeAll: false)
                VStack(spacing: 0) {
                    activityPreviewRow(isIncome: false)
                    DS.Colors.separator
                        .frame(height: 1)
                        .padding(.leading, 58)
                    activityPreviewRow(isIncome: true)
                    DS.Colors.separator
                        .frame(height: 1)
                        .padding(.leading, Sample.rowInset)
                    HStack {
                        Text("View all")
                            .font(DS.Font.system(size: 16, weight: .semibold))
                            .foregroundStyle(DS.Colors.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(DS.Font.system(size: 13, weight: .semibold))
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                    .padding(.horizontal, Sample.rowInset)
                    .frame(height: 44)
                }
                .padding(.vertical, 4)
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous)
                        .strokeBorder(DS.Colors.hairline, lineWidth: 1)
                )
            }
        }
    }

    private func activityPreviewHeader(title: String, seeAll: Bool) -> some View {
        HStack {
            Text(title)
                .font(DS.Font.system(size: seeAll ? 17 : 15, weight: seeAll ? .bold : .semibold))
                .foregroundStyle(seeAll ? DS.Colors.textPrimary : DS.Colors.textSecondary)
            Spacer()
            if seeAll {
                HStack(spacing: 4) {
                    Text("See all")
                        .font(DS.Font.system(size: 14, weight: .medium))
                    Image(systemName: "chevron.right")
                        .font(DS.Font.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(DS.Colors.accent)
            }
        }
    }

    private func activityPreviewCard(isIncome: Bool) -> some View {
        activityPreviewRow(isIncome: isIncome)
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous)
                    .strokeBorder(DS.Colors.hairline, lineWidth: 1)
            )
    }

    private func activityPreviewRow(isIncome: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isIncome ? "banknote.fill" : "cart.fill")
                .font(DS.Font.system(size: 14, weight: .semibold))
                .foregroundStyle(isIncome ? DS.Colors.green : DS.Colors.accent)
                .frame(width: 36, height: 36)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                        .fill(isIncome ? DS.Colors.green.opacity(0.16) : DS.Colors.leafSoft)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(isIncome ? Sample.salaryTitle : Sample.groceryTitle)
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(isIncome ? Sample.salarySubtitle : Sample.grocerySubtitle)
                    .font(DS.Font.system(size: 12))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            Spacer(minLength: 8)
            Text(isIncome ? Sample.salaryAmount : Sample.groceryAmount)
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(isIncome ? DS.Colors.green : DS.Colors.textPrimary)
        }
        .padding(.horizontal, 12)
        .frame(height: 56)
    }

    private var choiceSeparator: some View {
        DS.Colors.separator
            .frame(height: 1)
            .padding(.leading, Sample.rowInset)
    }

    private func choiceRow(
        title: String,
        subtitle: String,
        isActive: Bool,
        swatch: ThemePalette? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
            HapticsEngine.shared.action()
        } label: {
            HStack(spacing: 12) {
                if let swatch {
                    paletteSwatch(swatch)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(DS.Font.system(size: 16, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text(subtitle)
                        .font(DS.Font.system(size: 13))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
                Spacer(minLength: 0)
                if isActive {
                    Image(systemName: "checkmark.circle.fill")
                        .font(DS.Font.system(size: 18, weight: .semibold))
                        .foregroundStyle(DS.Colors.accent)
                }
            }
            .padding(.horizontal, Sample.rowInset)
            .frame(minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(DS.Motion.snappy, value: isActive)
    }

    private func paletteSwatch(_ palette: ThemePalette) -> some View {
        GlossTile(icon: "circle.hexagongrid.fill", colorHex: palette.leaf, size: 40)
            .accessibilityHidden(true)
    }

    private func themeCard(_ option: AppSettings.Appearance) -> some View {
        choiceCard(title: option.title, isActive: settings.appearance == option) {
            settings.appearance = option
        } preview: {
            preview(for: option)
        }
    }

    private func fontCard(_ font: AppFont) -> some View {
        choiceCard(title: font.title, isActive: settings.font == font) {
            settings.font = font
        } preview: {
            VStack(spacing: 2) {
                Text("Aa")
                    .font(font.font(size: 30, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text("1 234")
                    .font(font.figure(size: 13, weight: .bold))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            .frame(height: 58)
        }
    }

    private func choiceCard<Preview: View>(
        title: String,
        isActive: Bool,
        action: @escaping () -> Void,
        @ViewBuilder preview: () -> Preview
    ) -> some View {
        Button {
            action()
            HapticsEngine.shared.action()
        } label: {
            VStack(spacing: 10) {
                preview()
                HStack(spacing: 5) {
                    if isActive {
                        Image(systemName: "checkmark.circle.fill")
                            .font(DS.Font.system(size: 13, weight: .semibold))
                            .foregroundStyle(DS.Colors.accent)
                    }
                    Text(title)
                        .font(DS.Font.system(size: 14, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .padding(.horizontal, 6)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                .strokeBorder(isActive ? DS.Colors.accent : .clear, lineWidth: 2)
        )
        .animation(DS.Motion.snappy, value: isActive)
    }

    @ViewBuilder
    private func preview(for option: AppSettings.Appearance) -> some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
        ZStack {
            switch option {
            case .light:
                shape.fill(Color(hex: 0xEDF4F3))
                miniContent(card: .white, line: Color(hex: 0xC9D6D4))
            case .dark:
                shape.fill(Color(hex: 0x0B1112))
                miniContent(card: Color(hex: 0x1E2426), line: Color(hex: 0x394345))
            case .system:
                HStack(spacing: 0) {
                    Color(hex: 0xEDF4F3)
                    Color(hex: 0x0B1112)
                }
                .clipShape(shape)
                miniContent(card: Color.gray.opacity(0.5), line: Color.gray.opacity(0.35))
            }
        }
        .frame(width: 60, height: 76)
        .overlay(shape.strokeBorder(DS.Colors.separator, lineWidth: 1))
    }

    private func miniContent(card: Color, line: Color) -> some View {
        VStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 4).fill(card).frame(height: 22)
            RoundedRectangle(cornerRadius: 2).fill(line).frame(height: 5)
            RoundedRectangle(cornerRadius: 2).fill(line).frame(width: 26, height: 5)
            Spacer(minLength: 0)
        }
        .padding(8)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(DS.Font.system(size: 15))
            .foregroundStyle(DS.Colors.textSecondary)
            .padding(.horizontal, 4)
    }
}
