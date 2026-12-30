import SwiftUI
import CloudKit

/// Everything that moves data in or out of the app, gathered on one screen:
/// sync, backups, export and the destructive delete.
struct DataManagementView: View {
    let deps: AppDependencies
    @State private var isDeleteConfirmationPresented = false
    @State private var isDeleting = false
    @State private var deleteErrorMessage: String?
    @State private var iCloudAccountStatus: CKAccountStatus?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    groupedCard {
                        iCloudRow
                    }

                    groupedCard {
                        link(icon: "folder.fill", title: "Local backup", tint: DS.Colors.Icon.blue) {
                            BackupsView(location: .device, deps: deps)
                        }
                        groupedDivider
                        link(icon: "icloud.fill", title: "iCloud Drive backup", tint: DS.Colors.Icon.blue) {
                            BackupsView(location: .iCloudDrive, deps: deps)
                        }
                        groupedDivider
                        link(icon: "square.and.arrow.up", title: "Export data", tint: DS.Colors.Icon.teal) {
                            ExportView(deps: deps)
                        }
                    }

                    groupedCard {
                        Button {
                            isDeleteConfirmationPresented = true
                        } label: {
                            deleteRow
                        }
                        .buttonStyle(.plain)
                        .disabled(isDeleting)
                    }
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Data management")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshiCloudStatus() }
        .alert(
            "Delete all data?",
            isPresented: $isDeleteConfirmationPresented
        ) {
            Button("Delete everything", role: .destructive) { deleteAllData() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Operations, accounts, categories and recurring payments will be deleted permanently. This can't be undone.")
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { deleteErrorMessage != nil },
                set: { if !$0 { deleteErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { deleteErrorMessage = nil }
        } message: {
            Text(deleteErrorMessage ?? "")
        }
    }

    // MARK: - Rows

    private func link<Destination: View>(
        icon: String,
        title: String,
        tint: Color,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            row(icon: icon, title: title, tint: tint) {
                Image(systemName: "chevron.right")
                    .font(DS.Font.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
        }
        .buttonStyle(.dsRow)
    }

    private var iCloudRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            row(
                icon: "arrow.triangle.2.circlepath.icloud.fill",
                title: "iCloud sync",
                tint: DS.Colors.Icon.blue
            ) {
                Text(iCloudStatusTitle)
                    .font(DS.Font.system(size: 12, weight: .semibold))
                    .foregroundStyle(iCloudStatusColor)
            }
            Text(iCloudStatusDetail)
                .font(DS.Font.system(size: 13))
                .foregroundStyle(DS.Colors.textTertiary)
                .padding(.horizontal, Layout.rowInset)
                .padding(.bottom, 8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("iCloud sync, \(iCloudStatusTitle). \(iCloudStatusDetail)")
    }

    private var iCloudStatusTitle: String {
        guard deps.isCloudSyncEnabled else { return "Off" }
        switch iCloudAccountStatus {
        case .available: return "On"
        case .noAccount: return "Sign in"
        case .restricted, .temporarilyUnavailable: return "Unavailable"
        case .couldNotDetermine, .none: return "Checking"
        @unknown default: return "Checking"
        }
    }

    private var iCloudStatusColor: Color {
        guard deps.isCloudSyncEnabled, iCloudAccountStatus == .available else {
            return DS.Colors.textTertiary
        }
        return DS.Colors.green
    }

    private var iCloudStatusDetail: String {
        guard deps.isCloudSyncEnabled else {
            return DataStack.cloudServicesEnabled
                ? "Couldn't enable iCloud on this device."
                : "iCloud is disabled in this build. Data is stored on this device."
        }
        switch iCloudAccountStatus {
        case .available:
            return "Operations, accounts, categories, budgets and recurring payments sync across your Apple devices."
        case .noAccount:
            return "Sign in to iCloud in Settings to sync this data."
        case .restricted:
            return "iCloud is restricted on this device."
        case .temporarilyUnavailable:
            return "iCloud is temporarily unavailable."
        case .couldNotDetermine, .none:
            return "Checking iCloud status."
        @unknown default:
            return "Checking iCloud status."
        }
    }

    private var deleteRow: some View {
        HStack(spacing: Layout.iconGap) {
            iconTile("trash.fill", tint: DS.Colors.Icon.red)
            Text("Delete data")
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.Icon.red)
            Spacer(minLength: 8)
            if isDeleting {
                ProgressView().tint(DS.Colors.textSecondary)
            }
        }
        .padding(.horizontal, Layout.rowInset)
        .frame(height: Layout.rowHeight)
        .contentShape(Rectangle())
        .opacity(isDeleting ? 0.6 : 1)
    }

    private func row<Trailing: View>(
        icon: String,
        title: String,
        tint: Color,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: Layout.iconGap) {
            iconTile(icon, tint: tint)
            Text(title)
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
            Spacer()
            trailing()
        }
        .padding(.horizontal, Layout.rowInset)
        .frame(height: Layout.rowHeight)
        .contentShape(Rectangle())
    }

    private func iconTile(_ icon: String, tint: Color) -> some View {
        Image(systemName: icon)
            .font(DS.Font.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: Layout.icon, height: Layout.icon)
            .background(
                tint,
                in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
            )
    }

    // MARK: - Layout

    private enum Layout {
        static let rowHeight: CGFloat = 56
        static let icon: CGFloat = 30
        static let iconGap: CGFloat = 12
        static let rowInset: CGFloat = 16
        static var separatorInset: CGFloat { rowInset + icon + iconGap }
    }

    private func groupedCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .padding(.vertical, 6)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private var groupedDivider: some View {
        DS.Colors.separator
            .frame(height: 1)
            .padding(.leading, Layout.separatorInset)
    }

    private func refreshiCloudStatus() async {
        guard DataStack.cloudServicesEnabled else { return }
        let container = CKContainer(identifier: DataStack.cloudKitContainerIdentifier)
        iCloudAccountStatus = try? await container.accountStatus()
    }

    private func deleteAllData() {
        guard !isDeleting else { return }
        isDeleting = true
        Task {
            do {
                try await deps.eraseAllData()
                HapticsEngine.shared.saved()
                isDeleting = false
                dismiss()
            } catch {
                isDeleting = false
                deleteErrorMessage = error.localizedDescription
            }
        }
    }
}
