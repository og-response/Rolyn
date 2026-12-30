import PhotosUI
import SwiftUI

struct IconPickerSheet: View {

    enum Source: String, CaseIterable, Identifiable {
        case photo = "Photo"
        case brands = "Brands"
        case emoji = "Emoji"
        case symbols = "Symbols"

        var id: String { rawValue }
    }

    @Binding var icon: String
    @Binding var colorHex: UInt32
    @Binding var photo: PhotoIconDraft?
    let logos: any LogoProvider
    var suggestions: [String] = []
    var onFindLogo: (() -> Void)?
    var onPickBrand: ((Data) -> Void)?

    @State private var source: Source
    @State private var query = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var brandLogos: [String: Data] = [:]
    @State private var brandMisses: Set<String> = []
    @State private var loadingBrand: String?
    @State private var pickedBrand: String?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 6)
    private let brandColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    init(
        icon: Binding<String>,
        colorHex: Binding<UInt32>,
        photo: Binding<PhotoIconDraft?>,
        logos: any LogoProvider,
        suggestions: [String] = [],
        onFindLogo: (() -> Void)? = nil,
        onPickBrand: ((Data) -> Void)? = nil
    ) {
        _icon = icon
        _colorHex = colorHex
        _photo = photo
        self.logos = logos
        self.suggestions = suggestions
        self.onFindLogo = onFindLogo
        self.onPickBrand = onPickBrand
        _source = State(initialValue: {
            if photo.wrappedValue != nil { return .photo }
            return IconCatalog.isEmoji(icon.wrappedValue) ? .emoji : .symbols
        }())
    }

    var body: some View {
        ZStack {
            AuraBackground()
            VStack(spacing: 14) {
                sourcePicker
                colorRow

                if source != .photo {
                    searchField
                }

                content
            }
            .padding(.top, 30)
        }
        .presentationDetents([.fraction(0.68), .large])
        .presentationDragIndicator(.visible)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { await load(item) }
        }
    }

    private var sourcePicker: some View {
        Picker("", selection: $source) {
            ForEach(Source.allCases) { option in
                Text(option.rawValue).tag(option)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, DS.Spacing.margin)
    }

    private var colorRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                customSwatch
                ForEach(CatalogPresets.colors, id: \.self) { value in
                    Button {
                        colorHex = value
                        HapticsEngine.shared.keyTap()
                    } label: {
                        Circle()
                            .fill(Color(hex: value))
                            .frame(width: 44, height: 44)
                            .overlay(selectionRing(isOn: value == colorHex))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.vertical, 7)
        }
    }

    private var customSwatch: some View {
        ZStack {
            Circle()
                .fill(AngularGradient(
                    colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red],
                    center: .center
                ))
                .overlay(Circle().fill(Color(hex: colorHex)).scaleEffect(0.46))

            ColorPicker("", selection: customColor, supportsOpacity: false)
                .labelsHidden()
                .scaleEffect(1.7)
                .opacity(0.02)
        }
        .frame(width: 44, height: 44)
        .overlay(selectionRing(isOn: !CatalogPresets.colors.contains(colorHex)))
    }

    private var customColor: Binding<Color> {
        Binding(
            get: { Color(hex: colorHex) },
            set: { colorHex = $0.hexValue }
        )
    }

    private func selectionRing(isOn: Bool) -> some View {
        Circle()
            .strokeBorder(DS.Colors.textPrimary, lineWidth: isOn ? 2.5 : 0)
            .padding(-3.5)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textTertiary)
            TextField(
                "",
                text: $query,
                prompt: Text("Search icon…").foregroundStyle(DS.Colors.textSecondary)
            )
            .font(DS.Font.system(size: 16))
            .foregroundStyle(DS.Colors.textPrimary)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)

            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(DS.Font.system(size: 15))
                        .foregroundStyle(DS.Colors.textDisabled)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Capsule().fill(DS.Colors.card))
        .overlay(Capsule().strokeBorder(DS.Colors.separator, lineWidth: 1))
        .padding(.horizontal, DS.Spacing.margin)
    }

    @ViewBuilder
    private var content: some View {
        switch source {
        case .photo: photoTab
        case .brands: brandsTab
        case .emoji:
            grid(emojiGroups.isEmpty) {
                suggestionSection
                emojiSections
            }
        case .symbols:
            grid(symbolGroups.isEmpty) {
                suggestionSection
                symbolSections
            }
        }
    }

    @ViewBuilder
    private func grid(_ isEmpty: Bool, @ViewBuilder sections: () -> some View) -> some View {
        if isEmpty {
            VStack {
                Spacer()
                Text("Nothing found")
                    .font(DS.Font.system(size: 15))
                    .foregroundStyle(DS.Colors.textTertiary)
                Spacer()
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    sections()
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private var symbolGroups: [IconCatalog.SymbolGroup] {
        IconCatalog.symbolGroups(matching: query)
    }

    private var emojiGroups: [IconCatalog.EmojiGroup] {
        IconCatalog.emojiGroups(matching: query)
    }

    @ViewBuilder
    private var suggestionSection: some View {
        if !suggestions.isEmpty, query.isEmpty {
            section("Suggested") {
                ForEach(suggestions, id: \.self) { value in
                    Button {
                        select(value)
                    } label: {
                        if IconCatalog.isEmoji(value) {
                            emojiTile(value)
                        } else {
                            CatalogIconPickerTile(
                                systemName: value,
                                isSelected: value == icon,
                                colorHex: colorHex
                            )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var symbolSections: some View {
        ForEach(symbolGroups) { group in
            section(group.title) {
                ForEach(group.symbols, id: \.self) { symbol in
                    Button {
                        select(symbol)
                    } label: {
                        CatalogIconPickerTile(
                            systemName: symbol,
                            isSelected: symbol == icon,
                            colorHex: colorHex
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var emojiSections: some View {
        ForEach(emojiGroups) { group in
            section(group.title) {
                ForEach(group.items) { item in
                    Button {
                        select(item.value)
                    } label: {
                        emojiTile(item.value)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func section(_ title: String, @ViewBuilder tiles: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textSecondary)
            LazyVGrid(columns: columns, spacing: 8) {
                tiles()
            }
        }
    }

    private func emojiTile(_ value: String) -> some View {
        let isSelected = value == icon
        return Text(value)
            .font(DS.Font.system(size: 26))
            .frame(height: 46)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.icon, style: .continuous)
                    .fill(isSelected ? Color(hex: colorHex).opacity(0.16) : DS.Colors.card)
            )
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: DS.Radius.icon, style: .continuous)
                        .strokeBorder(Color(hex: colorHex), lineWidth: 2)
                }
            }
    }

    private func select(_ value: String) {
        icon = value
        HapticsEngine.shared.keyTap()
    }

    private var brandGroups: [BrandCatalog.Group] {
        BrandCatalog.groups(matching: query)
    }

    @ViewBuilder
    private var brandsTab: some View {
        if !AppSettings.shared.brandLogoLookup {
            VStack(spacing: 8) {
                Spacer()
                Text("Brand logo lookup is off")
                    .font(DS.Font.system(size: 15, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
                Text("Turn it on in Settings to load company logos.")
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .multilineTextAlignment(.center)
                Spacer()
            }
            .padding(.horizontal, DS.Spacing.margin)
        } else {
            grid(brandGroups.isEmpty) {
                ForEach(brandGroups) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(group.title)
                            .font(DS.Font.system(size: 14))
                            .foregroundStyle(DS.Colors.textSecondary)
                        LazyVGrid(columns: brandColumns, spacing: 12) {
                            ForEach(group.brands) { brand in
                                Button { pick(brand) } label: { brandTile(brand) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private func brandTile(_ brand: BrandCatalog.Brand) -> some View {
        let isSelected = pickedBrand == brand.id
        return VStack(spacing: 5) {
            Group {
                if let data = brandLogos[brand.id], let image = AvatarImageCache.image(for: data) {
                    BrandLogoTile(image: image, side: 58, cornerRadius: DS.Radius.field, neutralBackground: DS.Colors.card)
                } else {
                    ZStack {
                        if loadingBrand == brand.id {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(brand.monogram)
                                .font(DS.Font.system(size: 20, weight: .semibold, design: .rounded))
                                .foregroundStyle(DS.Colors.textTertiary)
                        }
                    }
                    .frame(width: 58, height: 58)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous)
                            .fill(DS.Colors.card)
                    )
                }
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous)
                        .strokeBorder(Color(hex: colorHex), lineWidth: 3)
                }
            }

            Text(brand.name)
                .font(DS.Font.system(size: 10))
                .foregroundStyle(DS.Colors.textSecondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 26, alignment: .top)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .task(id: brand.id) { await loadLogo(brand) }
    }

    private func pick(_ brand: BrandCatalog.Brand) {
        if let data = brandLogos[brand.id] {
            apply(data, from: brand)
            return
        }
        loadingBrand = brand.id
        Task {
            brandMisses.remove(brand.id)
            await loadLogo(brand)
            loadingBrand = nil
            if let data = brandLogos[brand.id] { apply(data, from: brand) }
        }
    }

    private func apply(_ data: Data, from brand: BrandCatalog.Brand) {
        pickedBrand = brand.id
        photo = nil
        onPickBrand?(data)
        HapticsEngine.shared.saved()
    }

    private func loadLogo(_ brand: BrandCatalog.Brand) async {
        guard AppSettings.shared.brandLogoLookup,
              brandLogos[brand.id] == nil,
              !brandMisses.contains(brand.id) else { return }
        guard let data = await logos.logo(forBrand: brand.domain) else {
            brandMisses.insert(brand.id)
            return
        }
        brandLogos[brand.id] = data
    }

    private var photoTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Photo settings")
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textSecondary)

            VStack(spacing: 0) {
                sliderRow("Zoom", icon: "plus.magnifyingglass", value: zoom, range: PhotoIconDraft.zoomRange)
                separator
                sliderRow("Horizontal", icon: "arrow.left.arrow.right", value: offsetX, range: PhotoIconDraft.offsetRange)
                separator
                sliderRow("Vertical", icon: "arrow.up.arrow.down", value: offsetY, range: PhotoIconDraft.offsetRange)
            }
            .padding(.vertical, 4)
            .dsSurfaceCard(cornerRadius: DS.Radius.card)

            HStack(spacing: 10) {
                PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                    IconPhotoPickerLabel()
                }

                if let onFindLogo {
                    Button {
                        onFindLogo()
                        HapticsEngine.shared.keyTap()
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(DS.Font.system(size: 16, weight: .semibold))
                            .foregroundStyle(DS.Colors.textPrimary)
                            .frame(width: 54, height: 54)
                            .background(Circle().fill(DS.Colors.card))
                            .overlay(Circle().strokeBorder(DS.Colors.separator, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            if photo != nil {
                Button {
                    photo = nil
                    photoItem = nil
                    HapticsEngine.shared.keyTap()
                } label: {
                    Text("Remove photo")
                        .font(DS.Font.system(size: 15, weight: .medium))
                        .foregroundStyle(DS.Colors.spent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.top, 4)
    }

    private func sliderRow(
        _ title: String,
        icon: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(DS.Font.system(size: 15))
                    .foregroundStyle(photo == nil ? DS.Colors.textDisabled : DS.Colors.textPrimary)
                Spacer()
                Image(systemName: icon)
                    .font(DS.Font.system(size: 14, weight: .semibold))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            Slider(value: value, in: range)
                .tint(DS.Colors.textPrimary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .disabled(photo == nil)
    }

    private var separator: some View {
        DS.Colors.separator
            .frame(height: 1)
            .padding(.horizontal, 16)
    }

    private var zoom: Binding<Double> {
        Binding(get: { photo?.zoom ?? 1 }, set: { photo?.zoom = $0 })
    }

    private var offsetX: Binding<Double> {
        Binding(get: { photo?.offsetX ?? 0 }, set: { photo?.offsetX = $0 })
    }

    private var offsetY: Binding<Double> {
        Binding(get: { photo?.offsetY ?? 0 }, set: { photo?.offsetY = $0 })
    }

    private func load(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        let image = await Task.detached(priority: .userInitiated) {
            PhotoIconDraft.prepared(data)
        }.value
        guard let image else { return }
        photo = PhotoIconDraft(image: image)
        HapticsEngine.shared.saved()
    }
}

private struct IconPhotoPickerLabel: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "photo.on.rectangle")
                .font(DS.Font.system(size: 16, weight: .semibold))
            Text("Select custom photo")
                .font(DS.Font.system(size: 16, weight: .medium))
        }
        .foregroundStyle(DS.Colors.textPrimary)
        .frame(maxWidth: .infinity)
        .frame(height: 54)
        .background(Capsule().fill(DS.Colors.card))
        .overlay(Capsule().strokeBorder(DS.Colors.separator, lineWidth: 1))
    }
}

extension Color {
    var hexValue: UInt32 {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func channel(_ value: CGFloat) -> UInt32 {
            UInt32(max(0, min(255, (value * 255).rounded())))
        }
        return channel(red) << 16 | channel(green) << 8 | channel(blue)
    }
}
