import SwiftUI
import UniformTypeIdentifiers

struct ImportView: View {
    @State private var viewModel: ImportViewModel
    @State private var showPicker = false
    @State private var password = ""
    @State private var showRestoreConfirmation = false
    @FocusState private var passwordFocused: Bool
    @Environment(\.dismiss) private var dismiss

    private static let storeBackupType =
        UTType(filenameExtension: "store", conformingTo: .data) ?? .data
    private static let excelWorkbookType =
        UTType(filenameExtension: "xlsx", conformingTo: .data) ?? .data
    static let encryptedExportType =
        UTType(filenameExtension: "rolynexport", conformingTo: .data) ?? .data

    static let allowedContentTypes: [UTType] = [
        BackupLibrary.contentType, .json, .commaSeparatedText, .tabSeparatedText,
        excelWorkbookType, encryptedExportType, storeBackupType, .text, .data,
    ]

    init(deps: AppDependencies) {
        _viewModel = State(initialValue: ImportViewModel(deps: deps))
    }

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(spacing: 20) {
                    switch viewModel.stage {
                    case .idle:
                        intro
                    case .reading(let title):
                        progress(title)
                    case .locked:
                        unlockCard
                    case .preview(let plan):
                        previewCard(plan)
                    case .backupPreview(let archive):
                        backupPreviewCard(archive)
                    case .importing(let count):
                        progress(count == 1 ? "Importing 1 operation…" : "Importing \(count) operations…")
                    case .done(let result):
                        resultCard(result)
                    case .restoring:
                        progress("Restoring backup…")
                    case .restored(let summary):
                        restoredCard(summary)
                    case .failed(let title, let message):
                        failureCard(title: title, message: message)
                    }
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 16)
                .padding(.bottom, 32)
                .animation(DS.Motion.spring, value: stageKey)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle("Import")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(viewModel.isBusy)
        .fileImporter(
            isPresented: $showPicker,
            allowedContentTypes: Self.allowedContentTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task { await viewModel.load(url: url) }
            case .failure(let error):
                viewModel.pickerFailed(error)
            }
        }
        .alert("Restore this backup?", isPresented: $showRestoreConfirmation) {
            Button("Restore", role: .destructive) {
                Task { await viewModel.confirmRestore() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This replaces your current data with the full backup. A copy of your current data is saved in Local backup first.")
        }
    }

    private var stageKey: String {
        switch viewModel.stage {
        case .idle: "idle"
        case .reading: "reading"
        case .locked: "locked"
        case .preview: "preview"
        case .backupPreview: "backupPreview"
        case .importing: "importing"
        case .done: "done"
        case .restoring: "restoring"
        case .restored: "restored"
        case .failed: "failed"
        }
    }

    private func chooseFile() {
        viewModel.reset()
        password = ""
        showPicker = true
        HapticsEngine.shared.action()
    }

    private var encodingPicker: some View {
        Picker("Text encoding", selection: $viewModel.textEncoding) {
            ForEach(CSVTextDecoder.Encoding.allCases) { encoding in
                Text(encoding.displayName).tag(encoding)
            }
        }
        .tint(DS.Colors.textSecondary)
        .accessibilityIdentifier("import.textEncoding")
    }


    private var intro: some View {
        VStack(spacing: 18) {
            Image(systemName: "square.and.arrow.down")
                .font(DS.Font.system(size: 34, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .frame(width: 84, height: 84)
                .dsGlass(
                    in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous),
                    interactive: false
                )

            VStack(spacing: 6) {
                Text("Import data")
                    .font(DS.Font.system(size: 18, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text("Restore a Rolyn backup or add operations from an export or bank statement. You'll see what changes before anything is saved.")
                    .font(DS.Font.system(size: 14))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            supportedFilesCard

            encodingPicker

            Button("Choose file", action: chooseFile)
                .buttonStyle(.dsPrimary)
        }
    }

    private var supportedFilesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            fileKind(
                icon: "tablecells",
                title: "CSV, TSV or Excel (.xlsx)",
                detail: "Needs a Date and an Amount (or Debit and Credit) column. Type, Currency, Account, Category, Comment and Destination account are read too."
            )
            fileKind(
                icon: "building.columns",
                title: "JSON, OFX/QFX and QIF",
                detail: "Transaction tables and bank statements. Rows without an account go to the account open on Home."
            )
            fileKind(
                icon: "lock",
                title: "Encrypted Rolyn export (.rolynexport)",
                detail: "Asks for the password it was saved with."
            )
            fileKind(
                icon: "arrow.counterclockwise",
                title: "Rolyn backup (.rolynbackup)",
                detail: "Restores spaces, accounts, operations, categories, budgets and recurring payments. A copy of your current data is saved first."
            )
            Text("Importing the same statement again adds only what's new. Older .store backups are supported too.")
                .font(DS.Font.system(size: 13))
                .foregroundStyle(DS.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private func fileKind(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(DS.Font.system(size: 14, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .frame(width: 30, height: 30)
                .background(DS.Colors.tray, in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(detail)
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }


    private func progress(_ title: String) -> some View {
        VStack(spacing: 14) {
            ProgressView().tint(DS.Colors.textSecondary)
            Text(title)
                .font(DS.Font.system(size: 15))
                .foregroundStyle(DS.Colors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .transition(.opacity)
    }


    private var unlockCard: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(DS.Font.system(size: 28, weight: .semibold))
                .foregroundStyle(DS.Colors.accent)
                .frame(width: 72, height: 72)
                .dsSurfaceCircle()
            VStack(spacing: 6) {
                Text("Enter the export password")
                    .font(DS.Font.system(size: 18, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(viewModel.fileName)
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            SecureField("Password", text: $password)
                .textContentType(.password)
                .focused($passwordFocused)
                .submitLabel(.go)
                .onSubmit(unlock)
                .font(DS.Font.system(size: 17))
                .padding(.horizontal, 16)
                .frame(height: DS.Size.primaryButton)
                .background(DS.Colors.card, in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous)
                        .strokeBorder(viewModel.passwordError == nil ? DS.Colors.hairline : DS.Colors.spent, lineWidth: 1)
                )
            if let error = viewModel.passwordError {
                Text(error)
                    .font(DS.Font.system(size: 14))
                    .foregroundStyle(DS.Colors.spent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
            Button("Unlock", action: unlock)
                .buttonStyle(.dsPrimary)
                .disabled(password.isEmpty)
            secondaryButton("Choose another file", action: chooseFile)
        }
        .onAppear { passwordFocused = true }
        .transition(.opacity.combined(with: .offset(y: 12)))
    }

    private func unlock() {
        guard !password.isEmpty else { return }
        let typed = password
        Task { await viewModel.unlock(password: typed) }
    }


    private func backupPreviewCard(_ archive: BackupArchive) -> some View {
        VStack(spacing: 16) {
            Text("Full Rolyn backup")
                .font(DS.Font.system(size: 18, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
            Text(viewModel.fileName)
                .font(DS.Font.system(size: 13))
                .foregroundStyle(DS.Colors.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(archive.createdAt.formatted(date: .abbreviated, time: .shortened))
                .font(DS.Font.system(size: 13))
                .foregroundStyle(DS.Colors.textTertiary)
            VStack(spacing: 0) {
                summaryRow(icon: "square.stack", title: "Spaces", value: "\(archive.workspaces.count)")
                separator
                summaryRow(icon: "creditcard", title: "Accounts", value: "\(archive.accounts.count)")
                separator
                summaryRow(icon: "list.bullet", title: "Operations", value: "\(archive.transactions.count)")
                separator
                summaryRow(icon: "tag", title: "Categories", value: "\(archive.categories.count)")
                separator
                summaryRow(icon: "repeat", title: "Recurring payments", value: "\(archive.recurringRules.count)")
                separator
                summaryRow(icon: "chart.pie", title: "Budgets", value: "\(archive.budgets.count)")
                separator
                summaryRow(icon: "calendar", title: "Subscriptions", value: "\(archive.subscriptions.count)")
            }
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
            Text("Restoring replaces your current data. A copy is saved in Local backup first.")
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textSecondary)
                .multilineTextAlignment(.center)
            Button("Restore backup") { showRestoreConfirmation = true }
                .buttonStyle(.dsPrimary)
                .accessibilityIdentifier("import.restoreBackup")
            secondaryButton("Choose another file", action: chooseFile)
        }
    }

    private func restoredCard(_ summary: BackupSummary) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.circle.fill")
                .font(DS.Font.system(size: 44))
                .foregroundStyle(DS.Colors.leaf)
            Text("Backup restored")
                .font(DS.Font.system(size: 18, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
            Text("\(summary.operations) operations in \(summary.accounts) accounts")
                .font(DS.Font.system(size: 15))
                .foregroundStyle(DS.Colors.textSecondary)
            Button("Done") { dismiss() }.buttonStyle(.dsPrimary)
            secondaryButton("Import another file", action: chooseFile)
        }
    }

    private func previewCard(_ plan: ImportPlan) -> some View {
        let newCount = plan.rows.count - plan.duplicateCount
        return VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text(viewModel.fileName)
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(viewModel.destinationText)
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 0) {
                summaryRow(icon: "plus.circle", title: "New operations", value: "\(newCount)")
                if plan.duplicateCount > 0 {
                    separator
                    summaryRow(
                        icon: "checkmark.circle", title: "Already in Rolyn",
                        value: "\(plan.duplicateCount)", muted: true
                    )
                }
                if let balances = plan.statementBalances {
                    separator
                    summaryRow(
                        icon: "arrow.right.circle",
                        title: "Opening balance",
                        value: Formatters.money(
                            minor: balances.opening.amountMinor,
                            currency: balances.opening.currency
                        )
                    )
                    separator
                    summaryRow(
                        icon: "flag.checkered",
                        title: "Closing balance",
                        value: Formatters.money(
                            minor: balances.closing.amountMinor,
                            currency: balances.closing.currency
                        )
                    )
                }
                if let accountName = plan.statementBalanceAccountName {
                    separator
                    summaryRow(
                        icon: "arrow.trianglehead.2.clockwise.rotate.90",
                        title: "Starting balance fixed",
                        value: accountName
                    )
                }
                if plan.categoryAssignmentCount > 0 {
                    separator
                    summaryRow(
                        icon: "tag",
                        title: "Categories to update",
                        value: "\(plan.categoryAssignmentCount)"
                    )
                }
                if !plan.newWallets.isEmpty {
                    separator
                    summaryRow(icon: "creditcard", title: "New accounts", value: "\(plan.newWallets.count)")
                }
                if !plan.newCategories.isEmpty {
                    separator
                    summaryRow(icon: "tag", title: "New categories", value: "\(plan.newCategories.count)")
                }
                if plan.newRecurringRules > 0 {
                    separator
                    summaryRow(icon: "repeat", title: "New recurring payments", value: "\(plan.newRecurringRules)")
                }
                if !plan.problems.isEmpty {
                    separator
                    summaryRow(
                        icon: "exclamationmark.triangle",
                        title: "Can't import",
                        value: "\(plan.problems.count)",
                        muted: true
                    )
                }
            }
            .dsSurfaceCard(cornerRadius: DS.Radius.card)

            if !plan.newWallets.isEmpty {
                Text("New accounts: " + plan.newWallets.joined(separator: ", "))
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !plan.problems.isEmpty {
                problemsCard(plan.problems)
            }

            Button(importTitle(plan, newCount: newCount)) {
                Task { await viewModel.confirm() }
            }
            .buttonStyle(.dsPrimary)
            .disabled(!plan.hasChanges)

            secondaryButton("Choose another file", action: chooseFile)
        }
        .transition(.opacity.combined(with: .offset(y: 12)))
    }

    private func importTitle(_ plan: ImportPlan, newCount: Int) -> String {
        guard plan.hasChanges else { return "Nothing new to import" }
        switch newCount {
        case 0: return "Apply changes"
        case 1: return "Import 1 operation"
        default: return "Import \(newCount) operations"
        }
    }

    private func problemsCard(_ problems: [(line: Int, reason: String)]) -> some View {
        let isStore = viewModel.fileName.lowercased().hasSuffix(".store")
        return VStack(alignment: .leading, spacing: 8) {
            Text("Rows that can't be imported")
                .font(DS.Font.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
            ForEach(Array(problems.prefix(6).enumerated()), id: \.offset) { _, problem in
                Text(isStore ? problem.reason : "Row \(problem.line): \(problem.reason)")
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if problems.count > 6 {
                Text("…and \(problems.count - 6) more")
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }


    private func resultCard(_ result: ImportResult) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.circle.fill")
                .font(DS.Font.system(size: 44))
                .foregroundStyle(DS.Colors.leaf)
                .symbolEffect(.bounce, value: result.imported)

            Text("Import complete")
                .font(DS.Font.system(size: 18, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)

            VStack(spacing: 0) {
                summaryRow(icon: "plus.circle", title: "Operations added", value: "\(result.imported)")
                if result.skippedDuplicates > 0 {
                    separator
                    summaryRow(
                        icon: "checkmark.circle", title: "Already in Rolyn",
                        value: "\(result.skippedDuplicates)", muted: true
                    )
                }
                if result.createdWallets > 0 {
                    separator
                    summaryRow(icon: "creditcard", title: "Accounts created", value: "\(result.createdWallets)")
                }
                if result.createdCategories > 0 {
                    separator
                    summaryRow(icon: "tag", title: "Categories created", value: "\(result.createdCategories)")
                }
                if result.categorizedOperations > 0 {
                    separator
                    summaryRow(icon: "tag", title: "Categories updated", value: "\(result.categorizedOperations)")
                }
                if result.createdRecurringRules > 0 {
                    separator
                    summaryRow(icon: "repeat", title: "Recurring payments", value: "\(result.createdRecurringRules)")
                }
                if result.reconciledAccountBalance {
                    separator
                    summaryRow(
                        icon: "arrow.trianglehead.2.clockwise.rotate.90",
                        title: "Starting balance fixed",
                        value: "Yes"
                    )
                }
                if result.notImported > 0 {
                    separator
                    summaryRow(
                        icon: "exclamationmark.triangle", title: "Not imported",
                        value: "\(result.notImported)", muted: true
                    )
                }
            }
            .dsSurfaceCard(cornerRadius: DS.Radius.card)

            Button("Done") { dismiss() }
                .buttonStyle(.dsPrimary)
            secondaryButton("Import another file", action: chooseFile)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.97)))
    }

    private func failureCard(title: String, message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(DS.Font.system(size: 40))
                .foregroundStyle(DS.Colors.orange)
            Text(title)
                .font(DS.Font.system(size: 18, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
            Text(message)
                .font(DS.Font.system(size: 15))
                .foregroundStyle(DS.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            encodingPicker
            Button("Choose another file", action: chooseFile)
                .buttonStyle(.dsPrimary)
                .padding(.top, 6)
        }
        .padding(.top, 40)
        .transition(.opacity)
    }


    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(DS.Font.system(size: 15, weight: .medium))
                .foregroundStyle(DS.Colors.textSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: DS.Size.iconButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func summaryRow(
        icon: String, title: String, value: String, muted: Bool = false
    ) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(muted ? DS.Colors.textTertiary : DS.Colors.textPrimary)
                .frame(width: 32, height: 32)
                .dsGlass(
                    in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous),
                    interactive: false
                )
            Text(title)
                .font(DS.Font.system(size: 16))
                .foregroundStyle(muted ? DS.Colors.textSecondary : DS.Colors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 8)
            Text(value)
                .font(DS.Font.system(size: 16, weight: .semibold))
                .foregroundStyle(muted ? DS.Colors.textSecondary : DS.Colors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 58)
    }

    private var separator: some View {
        DS.Colors.separator
            .frame(height: 1)
            .padding(.leading, 62)
    }
}
