import Foundation
import Observation

@MainActor
@Observable
final class CategoryFormViewModel {

    enum Avatar: Int, CaseIterable {
        case image = 0
        case icon = 1
    }

    var name: String = "" {
        didSet { onNameChanged(from: oldValue) }
    }
    var icon: String
    var colorHex: UInt32
    var kind: CategoryKind
    var parentId: UUID?

    var photoDraft: PhotoIconDraft? {
        didSet { if photoDraft != nil { avatarPage = .image } }
    }

    private(set) var logoData: Data?
    private(set) var isSearchingLogo = false
    var avatarPage: Avatar = .icon

    private(set) var suggestedIcons: [String] = []

    private let original: Category
    let isNew: Bool
    private let logos: any LogoProvider
    private let iconSuggester: any IconSuggesting
    private var searchTask: Task<Void, Never>?
    private var suggestTask: Task<Void, Never>?
    private var lastQueriedName: String?
    /// The icon stops following the name once the user has picked one — either
    /// in the picker, from a template, or by having opened an existing category.
    private var iconIsUserChoice: Bool
    /// What the avatar falls back to when the current name matches nothing.
    private let defaultIcon: String

    init(
        category: Category?,
        draft: Category,
        logos: any LogoProvider,
        iconSuggester: any IconSuggesting = DisabledIconSuggester()
    ) {
        self.iconSuggester = iconSuggester
        let source = category ?? draft
        self.original = source
        self.isNew = category == nil
        self.iconIsUserChoice = category != nil
        self.defaultIcon = draft.icon
        self.logos = logos
        self.name = source.name
        self.icon = source.icon
        self.colorHex = source.colorHex
        self.kind = source.kind
        self.parentId = source.parentId
        self.logoData = source.imageData
        self.avatarPage = source.imageData != nil ? .image : .icon
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canSave: Bool { !trimmedName.isEmpty }
    var hasImage: Bool { photoDraft != nil || logoData != nil }

    /// Renders the chosen photo (256px JPEG) off the main actor; falls back to
    /// any existing logo bytes. Call before `makeCategory(imageData:)` on save.
    func renderedImageData() async -> Data? {
        guard avatarPage == .image else { return nil }
        guard let draft = photoDraft else { return logoData }
        let rendered = await Task.detached(priority: .userInitiated) {
            draft.rendered()
        }.value
        return rendered ?? logoData
    }

    func makeCategory(imageData: Data?) -> Category {
        Category(
            id: original.id,
            workspaceId: original.workspaceId,
            name: trimmedName,
            icon: icon,
            colorHex: colorHex,
            parentId: parentId,
            key: original.key,
            sortOrder: original.sortOrder,
            isSystem: original.isSystem,
            kind: kind,
            imageData: imageData,
            group: parentId == nil ? original.group : nil
        )
    }

    /// Templates predate the stable taxonomy and sometimes use legacy display names
    /// (`Food & Drinks`, `Fashion`). Resolve by visible name first, then by stable key.
    static func resolvedParentId(
        for template: CatalogPresets.CategoryTemplate,
        among candidates: [Category]
    ) -> UUID? {
        guard let parentName = template.parentName else { return nil }
        if let exact = candidates.first(where: {
            $0.name.caseInsensitiveCompare(parentName) == .orderedSame
        }) {
            return exact.id
        }

        let stableKey: String? = switch parentName.lowercased() {
        case "food & drinks": "category.food"
        case "fashion": "category.shopping"
        case "health & wellness": "category.health"
        default: nil
        }
        guard let stableKey else { return nil }
        return candidates.first(where: { $0.key == stableKey })?.id
    }

    func apply(_ template: CatalogPresets.CategoryTemplate, parentId: UUID? = nil) {
        name = template.name
        icon = template.icon
        colorHex = template.colorHex
        kind = template.kind
        self.parentId = parentId
        iconIsUserChoice = true
    }

    func selectIcon(_ value: String) {
        icon = value
        avatarPage = .icon
        iconIsUserChoice = true

        // The pick is the clearest statement of what this name means to this
        // person; the suggester keeps it for the next time it is typed.
        let name = trimmedName
        guard name.count >= IconMemory.minimumName else { return }
        let suggester = iconSuggester
        Task { await suggester.remember(value, for: name) }
    }

    func selectBrandLogo(_ data: Data) {
        photoDraft = nil
        logoData = data
        avatarPage = .image
    }

    func dropLogo() {
        logoData = nil
        if photoDraft == nil { avatarPage = .icon }
    }

    func findLogo() {
        searchTask?.cancel()
        lastQueriedName = nil
        let query = trimmedName
        guard query.count >= 2 else { return }
        photoDraft = nil
        searchTask = Task { [weak self] in
            await self?.searchLogo(for: query)
        }
    }

    private func onNameChanged(from oldValue: String) {
        guard trimmedName != oldValue.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        searchTask?.cancel()
        suggestTask?.cancel()
        let query = trimmedName
        guard query.count >= 2, query != lastQueriedName else { return }

        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await self?.searchLogo(for: query)
        }
        suggestTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await self?.suggestIcons(for: query)
        }
    }

    /// The best match fills the avatar straight away — typing the name is the
    /// whole gesture, and the rest of the row stays in the picker for a
    /// different choice. An icon the user picked themselves is never replaced.
    private func suggestIcons(for query: String) async {
        let found = await iconSuggester.emoji(for: query)
        guard !Task.isCancelled, query == trimmedName else { return }
        suggestedIcons = found

        guard !iconIsUserChoice else { return }
        // A name with no match must not keep the previous name's icon: the
        // avatar has to describe what is typed now, or nothing at all.
        icon = found.first ?? defaultIcon
        if photoDraft == nil, logoData == nil { avatarPage = .icon }
    }

    private func searchLogo(for query: String) async {
        lastQueriedName = query
        isSearchingLogo = true
        defer { isSearchingLogo = false }

        let found = await logos.logo(forBrand: query)
        guard !Task.isCancelled, query == trimmedName, let found else { return }
        logoData = found
        if photoDraft == nil { avatarPage = .image }
    }
}
