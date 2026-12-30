import SwiftUI

struct HomeShortcutsView: View {
    @State private var settings = AppSettings.shared

    private var ordered: [HomeShortcut] {
        settings.homeShortcuts + HomeShortcut.allCases.filter { !settings.homeShortcuts.contains($0) }
    }

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Choose up to \(HomeShortcut.maxSelected) shortcuts for the Home toolbar, and use the arrows to set their order.")
                        .font(DS.Font.system(size: 13))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, DS.Spacing.margin + 4)
                        .padding(.top, 4)

                    card
                }
                .padding(.top, 8)
                .padding(.bottom, 36)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Home shortcuts")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var card: some View {
        VStack(spacing: 0) {
            // Keyed by shortcut, not position, so a reorder slides the rows instead of relabelling them.
            ForEach(ordered) { shortcut in
                VStack(spacing: 0) {
                    if shortcut != ordered.first {
                        DS.Colors.separator.frame(height: 1).padding(.leading, 58)
                    }
                    row(shortcut)
                }
            }
        }
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
        .padding(.horizontal, DS.Spacing.margin)
        .animation(DS.Motion.spring, value: settings.homeShortcuts)
    }

    private func row(_ shortcut: HomeShortcut) -> some View {
        let position = settings.homeShortcuts.firstIndex(of: shortcut)
        let atCap = position == nil && settings.homeShortcuts.count >= HomeShortcut.maxSelected
        let title = Text(shortcut.title)
            .font(DS.Font.system(size: 16))
            .foregroundStyle(DS.Colors.textPrimary)
        return HStack(spacing: 12) {
            Image(systemName: shortcut.icon)
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(tint(shortcut), in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous))
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    title.fixedSize()
                    Spacer(minLength: 0)
                    controls(for: shortcut, position: position, atCap: atCap)
                }
                VStack(alignment: .leading, spacing: 0) {
                    title
                    controls(for: shortcut, position: position, atCap: atCap)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .frame(minHeight: 58)
        .opacity(atCap ? 0.45 : 1)
    }

    private func controls(for shortcut: HomeShortcut, position: Int?, atCap: Bool) -> some View {
        HStack(spacing: 0) {
            if let position {
                arrow("chevron.up", label: "Move \(shortcut.title) up", enabled: position > 0) { move(position, by: -1) }
                arrow("chevron.down", label: "Move \(shortcut.title) down",
                      enabled: position < settings.homeShortcuts.count - 1) { move(position, by: 1) }
            }
            Button { toggle(shortcut) } label: {
                Image(systemName: position != nil ? "checkmark.circle.fill" : "circle")
                    .font(DS.Font.system(size: 20))
                    .foregroundStyle(position != nil ? DS.Colors.accent : DS.Colors.textTertiary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(atCap)
            .accessibilityLabel(position != nil ? "Remove \(shortcut.title)" : "Add \(shortcut.title)")
        }
    }

    private func arrow(_ name: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(enabled ? DS.Colors.textSecondary : DS.Colors.textTertiary.opacity(0.35))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func move(_ index: Int, by offset: Int) {
        let target = index + offset
        guard settings.homeShortcuts.indices.contains(index),
              settings.homeShortcuts.indices.contains(target) else { return }
        settings.homeShortcuts.swapAt(index, target)
        HapticsEngine.shared.keyTap()
    }

    private func toggle(_ shortcut: HomeShortcut) {
        if let index = settings.homeShortcuts.firstIndex(of: shortcut) {
            settings.homeShortcuts.remove(at: index)
            HapticsEngine.shared.keyTap()
        } else if settings.homeShortcuts.count < HomeShortcut.maxSelected {
            settings.homeShortcuts.append(shortcut)
            HapticsEngine.shared.keyTap()
        }
    }

    private func tint(_ shortcut: HomeShortcut) -> Color {
        switch shortcut {
        case .insights: DS.Colors.Icon.purple
        case .statistics: DS.Colors.Icon.green
        case .budgets: DS.Colors.Icon.orange
        case .subscriptions: DS.Colors.Icon.indigo
        case .ask: DS.Colors.Icon.teal
        case .goals: DS.Colors.Icon.green
        case .plan: DS.Colors.Icon.blue
        }
    }
}
