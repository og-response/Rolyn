import SwiftUI

struct AddTransactionView: View {
    @State private(set) var viewModel: AddTransactionViewModel
    @State private var showScanner = false
    @State private var didConsumeScan = false
    @State private var scanCharged = false
    @State private var isSaving = false
    @State private var saveErrorMessage: String?
    @State private var showsPaywall = false
    @Environment(\.dismiss) private var dismiss

    private let onSave: ([Transaction]) async throws -> Void
    private let onDelete: ((UUID) -> Void)?
    private let deps: AppDependencies
    private let startWithScanner: Bool
    private let voicePrefill: ParsedVoiceTransaction?
    init(
        deps: AppDependencies,
        editing: Transaction? = nil,
        startWithScanner: Bool = false,
        voicePrefill: ParsedVoiceTransaction? = nil,
        onSave: @escaping ([Transaction]) async throws -> Void,
        onDelete: ((UUID) -> Void)? = nil
    ) {
        self.deps = deps
        self.startWithScanner = startWithScanner
        self.voicePrefill = voicePrefill
        _viewModel = State(initialValue: AddTransactionViewModel(deps: deps, editing: editing))
        self.onSave = onSave
        self.onDelete = onDelete
    }

    var body: some View {
        Group {
            if showScanner {
                scanSession
            } else if startWithScanner, !didConsumeScan {
                EntryBackdrop(viewModel: viewModel)
            } else {
                formContent
            }
        }
        .task {
            PerformanceKit.prepareForTransactionEntry()
            await viewModel.load()
            if let voicePrefill {
                await viewModel.applyVoice(voicePrefill)
            }
            if startWithScanner {
                showScanner = true
            }
        }
        .alert(
            "Couldn't save transaction",
            isPresented: Binding(
                get: { saveErrorMessage != nil },
                set: { if !$0 { saveErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { saveErrorMessage = nil }
        } message: {
            Text(saveErrorMessage ?? "Please try again.")
        }
    }

    private var scanSession: some View {
        ReceiptScanView(
            entry: viewModel,
            now: deps.clock.now,
            onConfirm: handleScanConfirm,
            onCancel: handleScanCancel
        )
    }

    private var formContent: some View {
        ZStack {
            EntryBackdrop(viewModel: viewModel)
            EntryLayout { metrics in
                VStack(spacing: 0) {
                    header

                    EntryAmount(viewModel: viewModel)

                    EntryChips(viewModel: viewModel, onNeedsPro: { showsPaywall = true })

                    details
                        .frame(height: viewModel.kind == .transfer ? nil : EntryMetrics.categories, alignment: .top)
                        .padding(.top, viewModel.kind == .transfer ? DS.Spacing.s : DS.Spacing.m)

                    EntryNoteField(viewModel: viewModel, height: metrics.key)
                        .padding(.top, DS.Spacing.s)

                    EntryKeypad(keyHeight: metrics.key, decimalSeparator: viewModel.decimalSeparator, onKey: press)
                        .equatable()
                        .padding(.top, DS.Spacing.s)

                    EntrySaveBar(viewModel: viewModel, isSaving: isSaving, height: metrics.save) { transaction in
                        await persist(
                            [transaction],
                            keepOpen: viewModel.keepOpenAfterSave,
                            merchantRuleTransaction: transaction
                        )
                    }
                    .padding(.vertical, metrics.saveGap)
                }
                .padding(.horizontal, DS.Spacing.margin)
                .animation(DS.Motion.snappy, value: viewModel.kind == .transfer)
                .animation(DS.Motion.snappy, value: viewModel.isCrossCurrency)
            }
        }
        .sheet(isPresented: $viewModel.showDatePicker) { datePickerSheet }
        .sheet(isPresented: $showsPaywall) { ProPaywallView() }
    }

    private var header: some View {
        GlassEffectContainer(spacing: DS.Spacing.s) {
            HStack(spacing: DS.Spacing.s) {
                EntryIconButton(systemName: "xmark", label: "Close", identifier: "add.close") { dismiss() }
                EntryKindSwitch(viewModel: viewModel)
                if viewModel.isEditing, let onDelete, let id = viewModel.editingTransaction?.id {
                    EntryIconButton(
                        systemName: "trash", label: "Delete", identifier: "add.delete", tint: DS.Colors.spent
                    ) {
                        HapticsEngine.shared.action()
                        dismiss()
                        onDelete(id)
                    }
                }
            }
        }
        .padding(.top, DS.Spacing.s)
    }

    private var details: some View {
        ZStack(alignment: .top) {
            if viewModel.kind == .transfer {
                EntryTransferPanel(viewModel: viewModel)
                    .transition(.opacity)
            } else {
                EntryCategoryRow(viewModel: viewModel, deps: deps, onError: { saveErrorMessage = $0 })
                    .transition(.opacity)
            }
        }
    }

    private func press(_ key: EntryKeypad.Key) {
        switch key {
        case .digit(let digit): viewModel.editAmount { $0.inputDigit(digit) }
        case .comma: viewModel.editAmount { $0.inputComma() }
        case .backspace: viewModel.editAmount({ $0.backspace() }, continuing: true)
        case .operation(let operation): viewModel.editAmount { $0.apply(operation) }
        }
    }

    private func handleScanConfirm(_ result: ReceiptScanResult) {
        guard !isSaving else { return }
        didConsumeScan = true
        if !scanCharged {
            scanCharged = true
            if !FreeTier.isUnlimited(.scan) { FreeTier.consume(.scan) }
        }
        switch result {
        case .single(let receipt):
            guard let transaction = viewModel.finishScanReview(receipt) else {
                showScanner = false
                return
            }
            Task { await persist([transaction], keepOpen: false, merchantRuleTransaction: transaction) }
        case .split(let items, let currency, let merchant, let date):
            let transactions = viewModel.makeSplitTransactions(
                items: items, currency: currency, merchant: merchant, date: date
            )
            guard !transactions.isEmpty else { return }
            Task { await persist(transactions, keepOpen: false) }
        }
    }

    @MainActor
    private func persist(
        _ transactions: [Transaction],
        keepOpen: Bool,
        merchantRuleTransaction: Transaction? = nil
    ) async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            try await onSave(transactions)
            if let merchantRuleTransaction {
                await viewModel.persistMerchantRuleIfNeeded(for: merchantRuleTransaction)
                await viewModel.saveRecurringRuleIfNeeded(for: merchantRuleTransaction)
            }
            HapticsEngine.shared.saved()
            if keepOpen {
                viewModel.prepareForNextEntry()
            } else {
                dismiss()
            }
        } catch {
            saveErrorMessage = (error as? LocalizedError)?.errorDescription
                ?? "The transaction wasn't saved. Please try again."
        }
    }

    private func handleScanCancel() {
        if startWithScanner, !didConsumeScan {
            dismiss()
        } else {
            showScanner = false
        }
    }

    private var datePickerSheet: some View {
        VStack {
            DatePicker("", selection: $viewModel.date, displayedComponents: [.date])
                .datePickerStyle(.graphical)
                .tint(DS.Colors.accent)
                .padding()
            Button("Done") { viewModel.showDatePicker = false }
                .font(DS.Font.system(size: 17, weight: .semibold))
                .tint(DS.Colors.accent)
                .padding(.bottom, 16)
        }
        .presentationDetents([.medium])
    }
}
