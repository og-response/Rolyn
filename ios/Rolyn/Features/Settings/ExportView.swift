import Observation
import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct GenericExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText, .pdf, .data] }

    private let data: Data

    init(data: Data) {
        self.data = data
    }

    init(csv: String) {
        self.data = Data(csv.utf8)
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

@MainActor
@Observable
final class ExportViewModel {
    enum ExportFormat: String, CaseIterable, Identifiable {
        case csv = "CSV"
        case pdf = "PDF"
        case encrypted = "Encrypted"

        var id: String { rawValue }
    }

    enum Stage: Equatable {
        case idle
        case preparing
        case ready(Int)
        case done(Int)
        case failed(String)
    }

    var selectedFormat: ExportFormat = .csv
    var custom = false
    private(set) var shareURLs: [URL] = []
    private var temporaryDirectory: URL?
    var password = ""
    var confirmPassword = ""

    private(set) var stage: Stage = .idle
    private(set) var document: GenericExportDocument?
    private(set) var suggestedFilename = "Rolyn-operations.csv"
    private(set) var activeContentType: UTType = .commaSeparatedText
    private(set) var summaryText = ""
    private(set) var operationCount: Int?
    private(set) var workspaceName = ""

    private let deps: AppDependencies
    private var loaded: (transactions: [Transaction], accounts: [Account], categories: [Category])?

    init(deps: AppDependencies) {
        self.deps = deps
    }

    var includesCatalog: Bool { custom && selectedFormat == .csv }

    var passwordProblem: String? {
        guard selectedFormat == .encrypted, !password.isEmpty else { return nil }
        if let message = ExportPasswordPolicy.validationMessage(for: password) { return message }
        guard !confirmPassword.isEmpty, confirmPassword != password else { return nil }
        return "The passwords don't match."
    }

    var canExport: Bool {
        guard operationCount != 0, stage != .preparing else { return false }
        guard selectedFormat == .encrypted else { return true }
        return ExportPasswordPolicy.validationMessage(for: password) == nil && password == confirmPassword
    }

    func loadSummary() async {
        do {
            let data = try await loadScope()
            loaded = data
            operationCount = data.transactions.count
            summaryText = Self.summary(for: data.transactions, workspace: workspaceName)
        } catch {
            summaryText = "Couldn't read your operations."
        }
    }

    func prepare() async -> Bool {
        guard canExport else { return false }

        clearTemporaryFiles()
        stage = .preparing
        do {
            let data = if let loaded { loaded } else { try await loadScope() }
            let (transactions, accounts, categories) = data
            guard !transactions.isEmpty else {
                stage = .failed("There are no operations to export yet.")
                return false
            }

            let format = selectedFormat
            let customExport = custom && format != .encrypted
            let exportPassword = password
            let scopeTitle = workspaceName
            let main = (accounts.first(where: \.isMain) ?? accounts.first)?.currency
            await deps.refreshExchangeRates(for: accounts)
            let rates = deps.totalRates()
            let fileData = try await Task.detached(priority: .userInitiated) { () -> Data in
                switch format {
                case .pdf:
                    return try TransactionPDFExporter.makePDF(
                        transactions: transactions, accounts: accounts, categories: categories,
                        custom: customExport, scopeTitle: scopeTitle
                    )
                case .csv, .encrypted:
                    let csv = TransactionExporter.makeCSV(
                        transactions: transactions, accounts: accounts, categories: categories,
                        custom: customExport,
                        mainCurrency: rates.quotes.isEmpty ? nil : main, rates: rates
                    ).csv
                    guard format == .encrypted else { return Data(csv.utf8) }
                    return try EncryptedExportService.encrypt(data: Data(csv.utf8), password: exportPassword)
                }
            }.value

            let dateString = Self.filenameDate.string(from: Date())
            let stem = customExport ? "Rolyn-operations-detailed" : "Rolyn-operations"
            switch format {
            case .encrypted:
                suggestedFilename = "Rolyn-operations-\(dateString).rolynexport"
                activeContentType = ImportView.encryptedExportType
            case .pdf:
                suggestedFilename = "\(stem)-\(dateString).pdf"
                activeContentType = .pdf
            case .csv:
                suggestedFilename = "\(stem)-\(dateString).csv"
                activeContentType = .commaSeparatedText
            }
            document = GenericExportDocument(data: fileData)
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("Rolyn-export-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            temporaryDirectory = directory
            let file = directory.appendingPathComponent(suggestedFilename)
            try fileData.write(to: file, options: .atomic)
            shareURLs = [file]
            if customExport {
                let catalog = TransactionExporter.categoryCatalogCSV(categories: categories, transactions: transactions)
                let catalogURL = directory.appendingPathComponent("Rolyn-categories-\(dateString).csv")
                try Data(catalog.utf8).write(to: catalogURL, options: .atomic)
                shareURLs.append(catalogURL)
            }

            stage = .ready(transactions.count)
            return true
        } catch is CancellationError {
            clearTemporaryFiles()
            stage = .idle
            return false
        } catch {
            clearTemporaryFiles()
            stage = .failed("Couldn't prepare the export. Your data wasn't changed.")
            return false
        }
    }

    func didExport() {
        guard case .ready(let count) = stage else { return }
        stage = .done(count)
        clearPassword()
    }

    func didFailToSave() {
        stage = .failed("Couldn't save the file. Try again or choose another place.")
    }

    func didCancelSave() {
        document = nil
        clearTemporaryFiles()
        stage = .idle
    }

    func discardSensitiveState() {
        clearTemporaryFiles()
        document = nil
        clearPassword()
    }

    func reset() {
        clearTemporaryFiles()
        document = nil
        stage = .idle
    }

    func clearTemporaryFiles() {
        if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) }
        temporaryDirectory = nil
        shareURLs = []
    }

    static func operations(_ count: Int) -> String {
        count == 1 ? "1 operation" : "\(count.formatted()) operations"
    }

    private func clearPassword() {
        password = ""
        confirmPassword = ""
    }

    private func loadScope() async throws -> (transactions: [Transaction], accounts: [Account], categories: [Category]) {
        try await deps.bootstrap()
        let scope = try await deps.activeScope()
        workspaceName = scope.workspace.name
        async let loadedCategories = deps.categories.all(workspaceId: scope.workspace.id)
        let transactions = try await deps.transactions.inRange(
            Date.distantPast...Date.distantFuture,
            accountIds: scope.accounts.map(\.id)
        )
        return (transactions, scope.accounts, try await loadedCategories)
    }

    private static func summary(for transactions: [Transaction], workspace: String) -> String {
        guard let first = transactions.map(\.date).min(), let last = transactions.map(\.date).max() else {
            return "No operations to export yet."
        }
        let range = first.formatted(.dateTime.month(.abbreviated).year()) == last.formatted(.dateTime.month(.abbreviated).year())
            ? last.formatted(.dateTime.month(.abbreviated).year())
            : "\(first.formatted(.dateTime.month(.abbreviated).year())) – \(last.formatted(.dateTime.month(.abbreviated).year()))"
        return "\(operations(transactions.count)) in \(workspace) · \(range)"
    }

    private static let filenameDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

struct ExportView: View {
    @State private var viewModel: ExportViewModel
    @State private var showExporter = false
    @State private var showShareSheet = false

    init(deps: AppDependencies) {
        _viewModel = State(initialValue: ExportViewModel(deps: deps))
    }

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                content
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 16)
                    .padding(.bottom, 32)
                    .animation(DS.Motion.spring, value: viewModel.selectedFormat)
                    .animation(DS.Motion.spring, value: viewModel.stage)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle("Export")
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.loadSummary() }
        .fileExporter(
            isPresented: $showExporter,
            document: viewModel.document,
            contentType: viewModel.activeContentType,
            defaultFilename: viewModel.suggestedFilename
        ) { result in
            switch result {
            case .success:
                viewModel.didExport()
                HapticsEngine.shared.saved()
            case .failure(let error):
                let nsError = error as NSError
                guard !(nsError.domain == NSCocoaErrorDomain
                        && nsError.code == CocoaError.Code.userCancelled.rawValue) else {
                    viewModel.didCancelSave()
                    return
                }
                viewModel.didFailToSave()
            }
        }
        .sheet(isPresented: $showShareSheet, onDismiss: {
            if case .ready = viewModel.stage { viewModel.didCancelSave() }
            viewModel.clearTemporaryFiles()
        }) {
            ExportShareSheet(urls: viewModel.shareURLs) { completed, failed in
                if failed { viewModel.didFailToSave() }
                else if completed {
                    viewModel.didExport()
                    HapticsEngine.shared.saved()
                } else { viewModel.didCancelSave() }
                showShareSheet = false
            }
            .presentationDetents([.medium, .large])
        }
        .onDisappear { viewModel.discardSensitiveState() }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.stage {
        case .preparing:
            VStack(spacing: 14) {
                ProgressView().tint(DS.Colors.textSecondary)
                Text(viewModel.selectedFormat == .pdf ? "Laying out the PDF…" : "Preparing the file…")
                    .font(DS.Font.system(size: 15))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 60)
            .transition(.opacity)

        case .failed(let message):
            failure(message)

        case .idle, .ready, .done:
            intro
        }
    }

    private var intro: some View {
        VStack(spacing: 18) {
            Image(systemName: viewModel.selectedFormat == .encrypted ? "lock.shield.fill" : "square.and.arrow.up")
                .font(DS.Font.system(size: 34, weight: .semibold))
                .foregroundStyle(viewModel.selectedFormat == .encrypted ? DS.Colors.green : DS.Colors.textPrimary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 84, height: 84)
                .dsGlass(
                    in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous),
                    interactive: false,
                    tint: viewModel.selectedFormat == .encrypted ? DS.Colors.green.opacity(0.12) : nil
                )

            VStack(spacing: 6) {
                Text("Export operations")
                    .font(DS.Font.system(size: 18, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(viewModel.summaryText.isEmpty ? " " : viewModel.summaryText)
                    .font(DS.Font.system(size: 14))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .multilineTextAlignment(.center)
                    .contentTransition(.opacity)
            }

            Picker("Format", selection: $viewModel.selectedFormat) {
                ForEach(ExportViewModel.ExportFormat.allCases) { format in
                    Text(format.rawValue).tag(format)
                }
            }
            .pickerStyle(.segmented)
            .padding(.vertical, 4)

            if viewModel.selectedFormat == .encrypted {
                encryptedFieldsCard
                    .transition(.opacity.combined(with: .offset(y: -8)))
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Include IDs and category list", isOn: $viewModel.custom)
                        .font(DS.Font.system(size: 16))
                        .tint(DS.Colors.leaf)
                    if viewModel.custom {
                        Text("Adds account, category and merchant IDs, plus a second file that lists every category.")
                            .font(DS.Font.system(size: 13))
                            .foregroundStyle(DS.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(.opacity)
                    }
                }
                .transition(.opacity)
            }

            detailsCard

            if case .done(let count) = viewModel.stage {
                Label("Exported \(ExportViewModel.operations(count))", systemImage: "checkmark.circle.fill")
                    .font(DS.Font.system(size: 14, weight: .semibold))
                    .foregroundStyle(DS.Colors.green)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }

            Button(shareTitle) {
                HapticsEngine.shared.action()
                Task {
                    if await viewModel.prepare() {
                        showShareSheet = true
                    }
                }
            }
            .buttonStyle(.dsPrimary)
            .disabled(!viewModel.canExport)

            if !viewModel.custom || viewModel.selectedFormat == .encrypted {
                Button {
                    Task {
                        if await viewModel.prepare() { showExporter = true }
                    }
                } label: {
                    Text("Save to Files")
                        .font(DS.Font.system(size: 16, weight: .medium))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: DS.Size.iconButton)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!viewModel.canExport)
            }
        }
    }

    private var shareTitle: String {
        switch viewModel.selectedFormat {
        case .csv: "Share CSV"
        case .pdf: "Share PDF"
        case .encrypted: "Share encrypted file"
        }
    }

    private var encryptedFieldsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SecureField("Password", text: $viewModel.password)
                .textContentType(.newPassword)
                .padding(12)
                .dsGlass(
                    in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous),
                    interactive: true
                )

            SecureField("Repeat password", text: $viewModel.confirmPassword)
                .textContentType(.newPassword)
                .padding(12)
                .dsGlass(
                    in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous),
                    interactive: true
                )

            if let problem = viewModel.passwordProblem {
                Text(problem)
                    .font(DS.Font.system(size: 13, weight: .medium))
                    .foregroundStyle(DS.Colors.spent)
                    .transition(.opacity)
            }

            Text("Use 12 or more characters with a number or symbol, or a 20-character passphrase. Only Rolyn can open this file (Settings → Import), and a forgotten password can't be recovered.")
                .font(DS.Font.system(size: 12))
                .foregroundStyle(DS.Colors.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch viewModel.selectedFormat {
            case .csv:
                Label("Date, time, amount and currency of every operation", systemImage: "checkmark")
                Label("Account, category, subcategory and merchant", systemImage: "checkmark")
                Label("Operation IDs, so importing it again adds no duplicates", systemImage: "checkmark")
            case .pdf:
                Label("A readable list of every operation", systemImage: "checkmark")
                Label("For reading and printing; use CSV to move data", systemImage: "info.circle")
            case .encrypted:
                Label("The same contents as CSV, locked with your password", systemImage: "checkmark")
                Label("Opens again through Settings → Import", systemImage: "checkmark")
            }

            Divider().overlay(DS.Colors.separator)

            if viewModel.selectedFormat == .encrypted {
                Label("Protected with your password", systemImage: "lock.fill")
                    .foregroundStyle(DS.Colors.green)
            } else {
                Text("CSV and PDF files aren't encrypted. Anyone with the file can read it.")
                    .foregroundStyle(DS.Colors.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(DS.Font.system(size: 13))
        .foregroundStyle(DS.Colors.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(DS.Font.system(size: 40))
                .foregroundStyle(DS.Colors.orange)
            Text(message)
                .font(DS.Font.system(size: 15))
                .foregroundStyle(DS.Colors.textSecondary)
                .multilineTextAlignment(.center)
            Button("Try again") { viewModel.reset() }
                .buttonStyle(.dsPrimaryCompact)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
        .transition(.opacity)
    }
}

struct ExportShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    let onComplete: (Bool, Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, error in
            Task { @MainActor in onComplete(completed, error != nil) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
