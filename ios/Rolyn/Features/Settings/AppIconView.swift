import SwiftUI

struct AppIconOption: Identifiable {
    var id: String { alternateName ?? "primary" }
    let alternateName: String?
    let preview: String
    let title: String
    let subtitle: String
}

struct AppIconView: View {
    private let options: [AppIconOption] = [
        AppIconOption(alternateName: nil, preview: "IconOnyx",
                      title: "Onyx", subtitle: "The signature mark on graphite."),
        AppIconOption(alternateName: "AppIconDaylight", preview: "IconDaylight",
                      title: "Platinum", subtitle: "Brushed metal on a midnight face."),
        AppIconOption(alternateName: "AppIconAurora", preview: "IconAurora",
                      title: "Aurora", subtitle: "A bright blue gradient finish."),
        AppIconOption(alternateName: "AppIconPlatinum", preview: "IconPlatinum",
                      title: "Daylight", subtitle: "The dark mark on a clean white face."),
    ]

    @State private var current = UIApplication.shared.alternateIconName

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                        Button {
                            select(option)
                        } label: {
                            row(option)
                        }
                        .buttonStyle(.plain)
                        if index < options.count - 1 {
                            DS.Colors.separator
                                .frame(height: 1)
                                .padding(.leading, 96)
                        }
                    }
                }
                .padding(.vertical, 6)
                .dsSurfaceCard(cornerRadius: DS.Radius.card)
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("App Icon")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ option: AppIconOption) -> some View {
        HStack(spacing: 16) {
            Image(option.preview)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(option.title)
                    .font(DS.Font.system(size: 17, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(option.subtitle)
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if option.alternateName == current {
                Image(systemName: "checkmark.circle.fill")
                    .font(DS.Font.system(size: 20, weight: .semibold))
                    .foregroundStyle(DS.Colors.accent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func select(_ option: AppIconOption) {
        guard option.alternateName != current else { return }
        HapticsEngine.shared.action()
        UIApplication.shared.setAlternateIconName(option.alternateName) { error in
            if error == nil {
                current = option.alternateName
            }
        }
    }
}
