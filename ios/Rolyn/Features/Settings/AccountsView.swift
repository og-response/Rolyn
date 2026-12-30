import SwiftUI

struct AccountsView: View {
    private let deps: AppDependencies
    @State private var viewModel: AccountsViewModel
    @State private var openSwipeRow: UUID?
    @State private var draggingRow: UUID?
    @State private var dragOffset: CGFloat = 0
    @Environment(\.dismiss) private var dismiss
    private let showsDoneButton: Bool
    private let logos: any LogoProvider

    private enum Layout {
        static let rowHeight: CGFloat = 68
        static let spacing: CGFloat = 10
        static var stride: CGFloat { rowHeight + spacing }
    }

    init(deps: AppDependencies, showsDoneButton: Bool = false) {
        self.deps = deps
        self.showsDoneButton = showsDoneButton
        self.logos = deps.logoProvider()
        _viewModel = State(initialValue: AccountsViewModel(deps: deps))
    }

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(spacing: Layout.spacing) {
                    ForEach(viewModel.rows) { row in
                        let isLifted = draggingRow == row.id
                        Group {
                            if viewModel.canDelete {
                                SwipeToDeleteRow(
                                    rowID: row.id,
                                    openRow: $openSwipeRow,
                                    onDelete: {
                                        await viewModel.requestDelete(id: row.id)
                                        return false
                                    }
                                ) {
                                    accountRow(row)
                                }
                            } else {
                                accountRow(row)
                            }
                        }
                        .offset(y: isLifted ? dragOffset : 0)
                        .scaleEffect(isLifted ? 1.03 : 1)
                        .shadow(color: .black.opacity(isLifted ? 0.24 : 0), radius: 18, y: 8)
                        .zIndex(isLifted ? 1 : 0)
                        .gesture(reorderGesture(for: row.id))
                    }
                    addButton
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Accounts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .tint(DS.Colors.accent)
                }
            }
        }
        .task(id: deps.dataRevision) { await viewModel.load() }
        .sheet(isPresented: Binding(
            get: { viewModel.showsPaywall },
            set: { viewModel.showsPaywall = $0 }
        )) { ProPaywallView() }
        .sheet(isPresented: Binding(
            get: { viewModel.showForm },
            set: { viewModel.showForm = $0 }
        )) {
            AccountFormView(
                account: viewModel.editing,
                currentBalanceMinor: viewModel.editingBalanceMinor,
                draft: viewModel.makeDraft(),
                logos: logos
            ) { account in
                Task { await viewModel.save(account) }
            }
        }
        .confirmationDialog(
            "Delete account?",
            isPresented: Binding(
                get: { viewModel.showDeleteConfirmation },
                set: { viewModel.showDeleteConfirmation = $0 }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { Task { await viewModel.confirmDelete() } }
            Button("Cancel", role: .cancel) { viewModel.cancelDelete() }
        } message: {
            Text(viewModel.deleteMessage)
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { viewModel.errorMessage = nil }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    private func accountRow(_ row: AccountsViewModel.Row) -> some View {
        HStack(spacing: 8) {
            CategoryAvatar(
                imageData: row.imageData,
                icon: row.icon,
                colorHex: row.iconColorHex,
                size: 44
            )
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        accountName(row)
                        Text(row.includeInBalance ? row.currencyCode : "\(row.currencyCode) • not in total")
                            .font(DS.Font.system(size: 13.5))
                            .foregroundStyle(DS.Colors.textSecondary)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    accountBalance(row)
                        .fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        if !row.includeInBalance {
                            Image(systemName: "eye.slash")
                                .font(DS.Font.system(size: 11))
                                .foregroundStyle(DS.Colors.textSecondary)
                                .accessibilityLabel("Not included in total")
                        }
                        accountName(row)
                    }
                    accountBalance(row)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                Task { await viewModel.makeMain(id: row.id) }
            } label: {
                Image(systemName: row.isMain ? "star.fill" : "star")
                    .font(DS.Font.system(size: 16, weight: .semibold))
                    .foregroundStyle(row.isMain ? DS.Colors.accent : DS.Colors.textTertiary)
                    .frame(width: 44, height: DS.Size.iconButton)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(row.isMain)
            .accessibilityLabel(row.isMain ? "Main account" : "Make main account")
            Image(systemName: "chevron.right")
                .font(DS.Font.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colors.textTertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .frame(height: Layout.rowHeight)
        .dsSurfaceCard(cornerRadius: DS.Radius.pill)
        .contentShape(Rectangle())
        .onTapGesture { viewModel.startEdit(id: row.id) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text("Move up")) { moveByAccessibility(row.id, by: -1) }
        .accessibilityAction(named: Text("Move down")) { moveByAccessibility(row.id, by: 1) }
    }

    private func accountName(_ row: AccountsViewModel.Row) -> some View {
        Text(row.name)
            .font(DS.Font.system(size: 16.5, weight: .semibold))
            .foregroundStyle(DS.Colors.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
    }

    private func accountBalance(_ row: AccountsViewModel.Row) -> some View {
        Text(row.balanceText)
            .font(DS.Font.system(size: 16.5, weight: .semibold))
            .foregroundStyle(DS.Colors.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .monospacedDigit()
    }

    private func reorderGesture(for id: UUID) -> some Gesture {
        LongPressGesture(minimumDuration: 0.3)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                switch value {
                case .first(true):
                    beginDrag(id)
                case .second(true, let drag):
                    guard draggingRow == id, let drag else { return }
                    dragOffset = drag.translation.height
                    settleDrag(id)
                default:
                    break
                }
            }
            .onEnded { _ in endDrag() }
    }

    private func beginDrag(_ id: UUID) {
        guard viewModel.rows.count > 1, draggingRow != id else { return }
        openSwipeRow = nil
        dragOffset = 0
        HapticsEngine.shared.action()
        withAnimation(DS.Motion.snappy) { draggingRow = id }
    }

    private func settleDrag(_ id: UUID) {
        guard let from = viewModel.rows.firstIndex(where: { $0.id == id }) else { return }
        let shift = Int((dragOffset / Layout.stride).rounded())
        guard shift != 0 else { return }
        let to = min(max(from + shift, 0), viewModel.rows.count - 1)
        guard to != from else { return }

        dragOffset -= CGFloat(to - from) * Layout.stride
        HapticsEngine.shared.keyTap()
        withAnimation(DS.Motion.snappy) { viewModel.moveRow(from: from, to: to) }
    }

    private func endDrag() {
        guard draggingRow != nil else { return }
        withAnimation(DS.Motion.snappy) {
            dragOffset = 0
            draggingRow = nil
        }
        Task { await viewModel.persistOrder() }
    }

    private func moveByAccessibility(_ id: UUID, by shift: Int) {
        guard let from = viewModel.rows.firstIndex(where: { $0.id == id }) else { return }
        let to = from + shift
        guard viewModel.rows.indices.contains(to) else { return }
        withAnimation(DS.Motion.snappy) { viewModel.moveRow(from: from, to: to) }
        Task { await viewModel.persistOrder() }
    }

    private var addButton: some View {
        Button {
            viewModel.startCreate()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(DS.Font.system(size: 16, weight: .bold))
                Text("Add account")
                    .font(DS.Font.system(size: 16.5, weight: .semibold))
            }
            .foregroundStyle(DS.Colors.accent)
            .frame(maxWidth: .infinity)
            .frame(height: DS.Size.primaryButton)
            .dsGlass(
                in: RoundedRectangle(cornerRadius: DS.Radius.pill, style: .continuous),
                interactive: true,
                tint: DS.Colors.leafSoft
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.pill)
                    .strokeBorder(
                        DS.Colors.accent.opacity(0.45),
                        style: StrokeStyle(lineWidth: 1, dash: [6, 4])
                    )
            )
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
    }
}
