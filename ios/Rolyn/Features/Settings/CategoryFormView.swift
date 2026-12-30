import SwiftUI

struct CategoryFormView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: CategoryFormViewModel
    @State private var showIconPicker = false
    @State private var confirmingDelete = false
    @State private var cardAngle: Double = 0
    @State private var restAngle: Double = 0
    @FocusState private var nameFocused: Bool

    private let templates: [CatalogPresets.CategoryTemplate]
    private let parents: [Category]
    private let logos: any LogoProvider
    private let onSave: (Category) -> Void
    private let onDelete: (() -> Void)?

    init(
        category: Category?,
        draft: Category,
        templates: [CatalogPresets.CategoryTemplate],
        parents: [Category] = [],
        logos: any LogoProvider,
        iconSuggester: any IconSuggesting = DisabledIconSuggester(),
        onDelete: (() -> Void)? = nil,
        onSave: @escaping (Category) -> Void
    ) {
        _viewModel = State(initialValue: CategoryFormViewModel(
            category: category, draft: draft, logos: logos, iconSuggester: iconSuggester
        ))
        self.logos = logos
        self.templates = category == nil ? templates : []
        self.parents = parents
        self.onDelete = onDelete
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(spacing: 0) {
                        avatar
                            .padding(.top, 16)

                        fieldsCard
                            .padding(.top, 32)

                        if !visibleTemplates.isEmpty {
                            templatesRow
                                .padding(.top, 24)
                        }

                        if let onDelete {
                            Button(role: .destructive) {
                                HapticsEngine.shared.keyTap()
                                confirmingDelete = true
                            } label: {
                                Label("Delete category", systemImage: "trash")
                                    .font(DS.Font.system(size: 16, weight: .semibold))
                                    .foregroundStyle(DS.Colors.spent)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 52)
                                    .background(
                                        DS.Colors.spent.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 28)
                            .confirmationDialog(
                                "Delete “\(viewModel.trimmedName.isEmpty ? "this category" : viewModel.trimmedName)”?",
                                isPresented: $confirmingDelete,
                                titleVisibility: .visible
                            ) {
                                Button("Delete", role: .destructive) { onDelete() }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text("Its operations move to Uncategorized and any subcategories become top-level.")
                            }
                        }
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .sheetCloseButton()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await commit() } } label: {
                        Image(systemName: "checkmark")
                            .font(DS.Font.system(size: 16, weight: .semibold))
                        .foregroundStyle(viewModel.canSave ? DS.Colors.textPrimary : DS.Colors.textDisabled)
                    }
                    .disabled(!viewModel.canSave)
                }
            }
            .sheet(isPresented: $showIconPicker) {
                IconPickerSheet(
                    icon: Binding(get: { viewModel.icon }, set: { viewModel.selectIcon($0) }),
                    colorHex: Binding(get: { viewModel.colorHex }, set: { viewModel.colorHex = $0 }),
                    photo: Binding(get: { viewModel.photoDraft }, set: { viewModel.photoDraft = $0 }),
                    logos: logos,
                    suggestions: viewModel.suggestedIcons,
                    onFindLogo: { viewModel.findLogo() },
                    onPickBrand: { viewModel.selectBrandLogo($0) }
                )
            }
            .onChange(of: viewModel.kind) { _, _ in
                guard let parentId = viewModel.parentId,
                      visibleParents.contains(where: { $0.id == parentId })
                else {
                    viewModel.parentId = nil
                    return
                }
            }
        }
    }

    private var navigationTitle: String {
        if !viewModel.isNew { return "Edit category" }
        return viewModel.parentId == nil ? "New category" : "New subcategory"
    }

    private var avatar: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .topTrailing) {
                avatarCard

                Button {
                    showIconPicker = true
                    HapticsEngine.shared.keyTap()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(DS.Font.system(size: 13, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .frame(width: 34, height: 34)
                        .dsGlass(
                            in: Circle(),
                            interactive: true,
                            tint: Color(hex: 0x4A4A4F).opacity(0.28)
                        )
                        .overlay(Circle().strokeBorder(DS.Colors.background, lineWidth: 3))
                        .offset(x: 10, y: -8)
                }
                .buttonStyle(.plain)
            }

            if viewModel.hasImage {
                pageDots
            }

        }
    }

    @ViewBuilder
    private var avatarCard: some View {
        if viewModel.hasImage {
            ZStack {
                imageAvatar.modifier(AvatarCardFace(angle: cardAngle, faceAngle: 0))
                iconAvatar.modifier(AvatarCardFace(angle: cardAngle, faceAngle: 180))
            }
            .frame(width: 96, height: 96)
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .highPriorityGesture(turnGesture)
            .onTapGesture { turn(by: 180) }
            .onChange(of: viewModel.avatarPage) { _, page in
                guard face(at: restAngle) != page else { return }
                turn(by: 180, haptic: false)
            }
        } else {
            iconAvatar.frame(width: 96, height: 96)
        }
    }

    private static let degreesPerPoint = 1.7

    private var turnGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                cardAngle = restAngle - value.translation.height * Self.degreesPerPoint
            }
            .onEnded { value in
                let released = -value.translation.height * Self.degreesPerPoint
                let flicked = -value.predictedEndTranslation.height * Self.degreesPerPoint
                let travel = abs(flicked) > abs(released) ? flicked : released
                guard abs(travel) > 60 else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        cardAngle = restAngle
                    }
                    return
                }
                turn(by: travel > 0 ? 180 : -180)
            }
    }

    private func face(at angle: Double) -> CategoryFormViewModel.Avatar {
        Int((angle / 180).rounded()) % 2 == 0 ? .image : .icon
    }

    private func turn(by delta: Double, haptic: Bool = true) {
        restAngle += delta
        withAnimation(.spring(response: 0.5, dampingFraction: 0.78)) { cardAngle = restAngle }
        viewModel.avatarPage = face(at: restAngle)
        if haptic { HapticsEngine.shared.keyTap() }
    }

    @ViewBuilder
    private var imageAvatar: some View {
        if let draft = viewModel.photoDraft {
            PhotoIconPreview(draft: draft, side: 96)
        } else if let data = viewModel.logoData, let image = UIImage(data: data) {
            BrandLogoTile(image: image, side: 96, cornerRadius: DS.Radius.card)
        }
    }

    private var iconAvatar: some View {
        CategoryAvatar(
            imageData: nil,
            icon: viewModel.icon,
            colorHex: viewModel.colorHex,
            size: 96,
            cornerRadius: DS.Radius.card
        )
    }

    private var pageDots: some View {
        HStack(spacing: 6) {
            ForEach(CategoryFormViewModel.Avatar.allCases, id: \.rawValue) { page in
                let isActive = viewModel.avatarPage == page
                Button {
                    guard face(at: restAngle) != page else { return }
                    turn(by: 180)
                } label: {
                    Capsule()
                        .fill(isActive ? DS.Colors.textPrimary : DS.Colors.textDisabled)
                        .frame(width: isActive ? 18 : 6, height: 6)
                        .frame(height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .animation(DS.Motion.snappy, value: viewModel.avatarPage)
    }

    private var fieldsCard: some View {
        VStack(spacing: 0) {
            nameRow
            separator
            kindRow
            separator
            parentRow
        }
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private var nameRow: some View {
        HStack(spacing: 10) {
            TextField(
                "",
                text: Binding(get: { viewModel.name }, set: { viewModel.name = $0 }),
                prompt: Text("Category name").foregroundStyle(DS.Colors.textSecondary)
            )
            .font(DS.Font.system(size: 17))
            .foregroundStyle(DS.Colors.textPrimary)
            .focused($nameFocused)
            .autocorrectionDisabled()

            if !viewModel.name.isEmpty {
                Button {
                    viewModel.name = ""
                    viewModel.dropLogo()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(DS.Font.system(size: 17))
                        .foregroundStyle(DS.Colors.textDisabled)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 62)
    }

    private var kindRow: some View {
        HStack {
            Text("Type")
                .font(DS.Font.system(size: 17))
                .foregroundStyle(DS.Colors.textSecondary)
            Spacer()
            Menu {
                ForEach(CategoryKind.allCases) { option in
                    Button(option.title) { viewModel.kind = option }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(viewModel.kind.title)
                        .font(DS.Font.system(size: 17))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .fixedSize()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(DS.Font.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 62)
    }

    private var parentRow: some View {
        HStack {
            Text("Parent category")
                .font(DS.Font.system(size: 17))
                .foregroundStyle(DS.Colors.textSecondary)
            Spacer()
            parentControl
        }
        .padding(.horizontal, 20)
        .frame(height: 62)
    }

    @ViewBuilder
    private var parentControl: some View {
        if visibleParents.isEmpty {
            Text("No parent categories")
                .font(DS.Font.system(size: 15))
                .foregroundStyle(DS.Colors.textTertiary)
                .lineLimit(1)
        } else {
            Menu {
                Button("Not selected") { viewModel.parentId = nil }
                ForEach(visibleParents) { parent in
                    Button(parent.name) { viewModel.parentId = parent.id }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(parentName)
                        .font(DS.Font.system(size: 17))
                        .foregroundStyle(
                            viewModel.parentId == nil
                                ? DS.Colors.textSecondary
                                : DS.Colors.textPrimary
                        )
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(DS.Font.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
            }
        }
    }

    private var parentName: String {
        guard let id = viewModel.parentId,
              let parent = visibleParents.first(where: { $0.id == id }) else { return "Not selected" }
        return parent.name
    }

    private var visibleParents: [Category] {
        parents
            .filter { parent in
                parent.parentId == nil
                    && !parent.isSystem
                    && (parent.kind == .both || parent.kind == viewModel.kind)
            }
            .sorted { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    private var separator: some View {
        DS.Colors.separator
            .frame(height: 1)
            .padding(.horizontal, 20)
    }

    private var visibleTemplates: [CatalogPresets.CategoryTemplate] {
        CatalogPresets.suggestedCategoryTemplates(for: viewModel.kind).filter { candidate in
            templates.contains(where: { $0.id == candidate.id })
        }
    }

    private var templatesRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Quick start")
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textSecondary)
                .padding(.horizontal, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(visibleTemplates) { template in
                        Button {
                            let parentId = viewModel.parentId
                                ?? CategoryFormViewModel.resolvedParentId(
                                    for: template,
                                    among: visibleParents
                                )
                            viewModel.apply(template, parentId: parentId)
                            HapticsEngine.shared.keyTap()
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: template.icon)
                                    .font(DS.Font.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Color(hex: template.colorHex))
                                Text(template.name)
                                    .font(DS.Font.system(size: 14.5, weight: .medium))
                                    .foregroundStyle(DS.Colors.textPrimary)
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 38)
                            .background(Capsule().fill(DS.Colors.card))
                            .overlay(Capsule().strokeBorder(DS.Colors.separator, lineWidth: 1))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func commit() async {
        HapticsEngine.shared.saved()
        let imageData = await viewModel.renderedImageData()
        onSave(viewModel.makeCategory(imageData: imageData))
        dismiss()
    }
}

@MainActor
private struct AvatarCardFace: ViewModifier, @MainActor Animatable {
    var angle: Double
    var faceAngle: Double

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    private static let sheen = LinearGradient(
        colors: [.white.opacity(0), .white.opacity(0.5), .white.opacity(0)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    func body(content: Content) -> some View {
        let delta = angle - faceAngle
        let turned = (delta.truncatingRemainder(dividingBy: 360) + 540)
            .truncatingRemainder(dividingBy: 360) - 180
        let edgeOn = min(abs(turned) / 90, 1)

        return content
            .frame(width: 96, height: 96)
            .overlay {
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .fill(Self.sheen)
                    .opacity(edgeOn * 0.45)
                    .blendMode(.plusLighter)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .shadow(color: .black.opacity(0.35 * (1 - edgeOn)), radius: 14, y: 8)
            .scaleEffect(1 - 0.08 * edgeOn)
            .rotation3DEffect(.degrees(delta), axis: (x: 1, y: 0, z: 0), perspective: 0.55)
            .opacity(abs(turned) < 90 ? 1 : 0)
    }
}
