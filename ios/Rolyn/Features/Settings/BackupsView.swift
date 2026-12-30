import SwiftUI

@MainActor
@Observable
final class BackupsViewModel {
    enum Availability { case checking, available, unavailable }

    struct Row: Identifiable {
        let file: BackupFile
        let title: String
        let detail: String
        var id: URL { file.id }
    }

    struct Notice: Equatable {
        let text: String
        let isError: Bool
    }

    let location: BackupLocation
    private let deps: AppDependencies
    private var library: BackupLibrary?
    private(set) var availability: Availability = .checking
    private(set) var rows: [Row] = []
    private(set) var isWorking = false
    private(set) var notice: Notice?
    var pendingRestore: BackupArchive?
    var pendingDeletion: BackupFile?

    init(location: BackupLocation, deps: AppDependencies) {
        self.location = location
        self.deps = deps
    }

    var statusDetail: String {
        switch availability {
        case .checking: "Checking…"
        case .unavailable: "Turn on iCloud Drive for Rolyn in Settings."
        case .available:
            rows.first.map { "Last backup \($0.file.createdAt.formatted(.relative(presentation: .named)))" }
                ?? "No backups yet"
        }
    }

    var isAutomatic: Bool {
        get { AutomaticBackups.isEnabled(location) }
        set {
            AutomaticBackups.setEnabled(newValue, for: location)
            guard newValue else { return }
            Task {
                await AutomaticBackups.runIfDue(deps: deps)
                await reload()
            }
        }
    }

    func load() async {
        let location = location
        library = await Task.detached { location.directory().map(BackupLibrary.init(directory:)) }.value
        availability = library == nil ? .unavailable : .available
        await reload()
    }

    func backUpNow() async {
        guard let library, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let archive = try await deps.makeBackupArchive()
            try await Task.detached {
                try library.save(try archive.encoded(), createdAt: archive.createdAt, automatic: false)
            }.value
            notice = Notice(text: "Backed up \(Self.operations(archive.transactions.count))", isError: false)
            HapticsEngine.shared.saved()
        } catch {
            notice = Notice(text: "Couldn't back up. \(error.localizedDescription)", isError: true)
        }
        await reload()
    }

    func prepareRestore(_ file: BackupFile) async {
        await prepareRestore { try BackupLibrary.read(file.url) }
    }

    func prepareRestore(importedFrom url: URL) async {
        await prepareRestore {
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            return try BackupLibrary.read(url)
        }
    }

    func restore(_ archive: BackupArchive) async {
        pendingRestore = nil
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await deps.restoreBackupSafely(archive)
            notice = Notice(text: "Restored \(Self.operations(archive.transactions.count))", isError: false)
            HapticsEngine.shared.saved()
        } catch {
            notice = Notice(text: "Couldn't restore. \(error.localizedDescription) Your data wasn't changed.", isError: true)
        }
        await reload()
    }

    func delete(_ file: BackupFile) async {
        guard let library else { return }
        do {
            try await Task.detached { try library.delete(file) }.value
        } catch {
            notice = Notice(text: "Couldn't delete the backup. \(error.localizedDescription)", isError: true)
        }
        await reload()
    }

    func pickerFailed(_ error: Error) {
        notice = Notice(text: "Couldn't open the file. \(error.localizedDescription)", isError: true)
    }

    static func operations(_ count: Int) -> String {
        count == 1 ? "1 operation" : "\(count) operations"
    }

    private func prepareRestore(reading read: @escaping @Sendable () throws -> Data) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            pendingRestore = try await Task.detached { try BackupArchive.decode(try read()) }.value
        } catch {
            notice = Notice(text: error.localizedDescription, isError: true)
        }
    }

    private func reload() async {
        guard let library else {
            rows = []
            return
        }
        let files = await Task.detached { (try? library.files()) ?? [] }.value
        rows = files.map { file in
            let size = file.byteCount.map { Int64($0).formatted(.byteCount(style: .file)) } ?? "In iCloud"
            return Row(
                file: file,
                title: file.createdAt.formatted(date: .abbreviated, time: .shortened),
                detail: file.isAutomatic ? "Automatic · \(size)" : size
            )
        }
    }
}

struct BackupsView: View {
    @State private var viewModel: BackupsViewModel
    @State private var isImporting = false

    init(location: BackupLocation, deps: AppDependencies) {
        _viewModel = State(initialValue: BackupsViewModel(location: location, deps: deps))
    }

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    statusCard
                    if viewModel.availability == .available {
                        groupedSection("Automatic") { automaticRow }
                        groupedSection("Backups") { backupRows }
                    }
                }
                .animation(DS.Motion.spring, value: viewModel.rows.map(\.id))
                .animation(DS.Motion.spring, value: viewModel.notice?.text)
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle(viewModel.location.screenTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.load() }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [BackupLibrary.contentType, .json, .data]) { result in
            switch result {
            case .success(let url):
                Task { await viewModel.prepareRestore(importedFrom: url) }
            case .failure(let error):
                viewModel.pickerFailed(error)
            }
        }
        .alert(
            restoreTitle,
            isPresented: Binding(get: { viewModel.pendingRestore != nil }, set: { if !$0 { viewModel.pendingRestore = nil } }),
            presenting: viewModel.pendingRestore
        ) { archive in
            Button("Restore", role: .destructive) { Task { await viewModel.restore(archive) } }
            Button("Cancel", role: .cancel) { viewModel.pendingRestore = nil }
        } message: { archive in
            Text("Replaces your current data with \(BackupsViewModel.operations(archive.transactions.count)) in \(archive.accounts.count == 1 ? "1 account" : "\(archive.accounts.count) accounts"). A copy of it is saved first.")
        }
        .alert(
            "Delete this backup?",
            isPresented: Binding(get: { viewModel.pendingDeletion != nil }, set: { if !$0 { viewModel.pendingDeletion = nil } }),
            presenting: viewModel.pendingDeletion
        ) { file in
            Button("Delete", role: .destructive) { Task { await viewModel.delete(file) } }
            Button("Cancel", role: .cancel) { viewModel.pendingDeletion = nil }
        } message: { file in
            Text("The copy from \(file.createdAt.formatted(date: .abbreviated, time: .shortened)) is removed for good.")
        }
    }

    private var restoreTitle: String {
        guard let archive = viewModel.pendingRestore else { return "Restore backup?" }
        return "Restore the backup from \(archive.createdAt.formatted(date: .abbreviated, time: .shortened))?"
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: viewModel.location.icon)
                    .font(DS.Font.system(size: 20, weight: .semibold))
                    .foregroundStyle(DS.Colors.onIcon)
                    .frame(width: 44, height: 44)
                    .background(DS.Colors.Icon.blue, in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(viewModel.location.placeTitle)
                        .font(DS.Font.system(size: 17, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text(viewModel.statusDetail)
                        .font(DS.Font.system(size: 13))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if viewModel.availability == .available {
                Button { Task { await viewModel.backUpNow() } } label: {
                    ZStack {
                        Text("Back up now").opacity(viewModel.isWorking ? 0 : 1)
                        if viewModel.isWorking { ProgressView().tint(DS.Colors.onForest) }
                    }
                }
                .buttonStyle(.dsPrimary)
                .allowsHitTesting(!viewModel.isWorking)
                .accessibilityIdentifier("backups.backUpNow")
            }
            if let notice = viewModel.notice {
                Label(notice.text, systemImage: notice.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .font(DS.Font.system(size: 13, weight: .medium))
                    .foregroundStyle(notice.isError ? DS.Colors.Icon.orange : DS.Colors.green)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("backups.notice")
            }
        }
        .padding(DS.Spacing.cardPadding)
        .dsSurfaceCard(cornerRadius: Layout.cardRadius)
    }

    private var automaticRow: some View {
        HStack(spacing: Layout.iconGap) {
            iconChip("clock.arrow.circlepath", tint: DS.Colors.Icon.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("Back up every day")
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text("Keeps the last \(BackupLibrary.automaticKeepCount)")
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            Spacer(minLength: 8)
            Toggle("Back up every day", isOn: $viewModel.isAutomatic)
                .labelsHidden()
                .tint(DS.Colors.leaf)
        }
        .padding(.horizontal, Layout.rowInset)
        .padding(.vertical, 10)
        .frame(minHeight: Layout.rowHeight)
    }

    @ViewBuilder private var backupRows: some View {
        if viewModel.rows.isEmpty {
            Text("No backups yet")
                .font(DS.Font.system(size: 15))
                .foregroundStyle(DS.Colors.textTertiary)
                .padding(.horizontal, Layout.rowInset)
                .frame(maxWidth: .infinity, minHeight: Layout.rowHeight, alignment: .leading)
            groupedDivider
        }
        ForEach(viewModel.rows) { row in
            Menu {
                Button("Restore", systemImage: "arrow.counterclockwise") {
                    Task { await viewModel.prepareRestore(row.file) }
                }
                ShareLink(item: row.file.url) { Label("Share", systemImage: "square.and.arrow.up") }
                Button("Delete", systemImage: "trash", role: .destructive) {
                    viewModel.pendingDeletion = row.file
                }
            } label: {
                HStack(spacing: Layout.iconGap) {
                    iconChip("doc.fill", tint: DS.Colors.Icon.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title)
                            .font(DS.Font.system(size: 15, weight: .semibold))
                            .foregroundStyle(DS.Colors.textPrimary)
                        Text(row.detail)
                            .font(DS.Font.system(size: 13))
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "ellipsis")
                        .font(DS.Font.system(size: 15, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
                .padding(.horizontal, Layout.rowInset)
                .padding(.vertical, 8)
                .frame(minHeight: Layout.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("backups.row")
            groupedDivider
        }
        Button { isImporting = true } label: {
            HStack(spacing: Layout.iconGap) {
                iconChip("square.and.arrow.down", tint: DS.Colors.Icon.teal)
                Text("Restore from file…")
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, Layout.rowInset)
            .frame(minHeight: Layout.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isWorking)
        .accessibilityIdentifier("backups.restoreFromFile")
    }

    private func groupedSection(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(DS.Font.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
                .padding(.leading, 6)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0, content: content)
                .padding(.vertical, 6)
                .dsSurfaceCard(cornerRadius: Layout.cardRadius)
        }
    }

    private var groupedDivider: some View {
        DS.Colors.separator.frame(height: 1).padding(.leading, Layout.separatorInset)
    }

    private func iconChip(_ systemName: String, tint: Color) -> some View {
        Image(systemName: systemName)
            .font(DS.Font.system(size: 15, weight: .semibold))
            .foregroundStyle(DS.Colors.onIcon)
            .frame(width: Layout.icon, height: Layout.icon)
            .background(tint, in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous))
    }

    private enum Layout {
        static let rowHeight: CGFloat = 56
        static let cardRadius = DS.Radius.card
        static let icon: CGFloat = 30
        static let iconGap: CGFloat = 12
        static let rowInset: CGFloat = 16
        static var separatorInset: CGFloat { rowInset + icon + iconGap }
    }
}

private extension BackupLocation {
    var screenTitle: String {
        switch self {
        case .device: "Local backup"
        case .iCloudDrive: "iCloud Drive backup"
        }
    }

    var placeTitle: String {
        switch self {
        case .device: "On this device"
        case .iCloudDrive: "iCloud Drive"
        }
    }

    var icon: String {
        switch self {
        case .device: "folder.fill"
        case .iCloudDrive: "icloud.fill"
        }
    }
}
