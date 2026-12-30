import Foundation

enum CatalogPresets {

    // Currencies used to live here. They are in `CurrencyCatalog` now — one
    // home, so a new currency cannot be added with the wrong exponent in the
    // place nothing reads.

    static let RolynArtworkIcons = RolynArtworkMap.orderedSymbols

    static let accountIcons = withoutArtworkDuplicates(RolynArtworkIcons + [
        "dollarsign.circle.fill", "bitcoinsign.circle.fill", "briefcase.fill",
        "airplane", "star.fill",
    ])

    static let workspaceIcons = [
        "person.fill", "person.2.fill", "house.fill", "briefcase.fill",
        "building.2.fill", "airplane", "graduationcap.fill", "heart.fill",
        "cart.fill", "pawprint.fill", "leaf.fill", "star.fill",
    ]

    static let goalIcons = [
        "star.fill", "airplane", "house.fill", "car.fill", "gift.fill", "graduationcap.fill",
        "laptopcomputer", "camera.fill", "heart.fill", "pawprint.fill", "bicycle", "umbrella.fill",
    ]

    static let groupIcons = [
        "folder.fill", "house.fill", "cart.fill", "car.fill", "person.2.fill", "heart.fill",
        "airplane", "gamecontroller.fill", "graduationcap.fill", "briefcase.fill", "pawprint.fill", "star.fill",
    ]

    static let categoryIcons = withoutArtworkDuplicates(RolynArtworkIcons + [
        "fork.knife", "car.fill", "bolt.fill", "pills.fill", "tshirt.fill", "gamecontroller.fill",
        "film.fill", "music.note", "book.fill", "graduationcap.fill", "airplane",
        "pawprint.fill", "dumbbell.fill", "scissors", "wrench.and.screwdriver.fill",
        "phone.fill", "wifi", "briefcase.fill", "heart.fill", "birthday.cake.fill",
        "person.2.fill", "shoe.fill", "dollarsign.circle.fill", "tag.fill",
        "sofa.fill", "takeoutbag.and.cup.and.straw.fill", "fuelpump.fill", "parkingsign.circle.fill",
        "play.rectangle.fill", "app.fill", "person.crop.circle.badge.checkmark", "handbag.fill",
        "mouth.fill", "figure.and.child.holdinghands", "fish.fill", "percent", "star.fill",
        "arrow.uturn.backward.circle.fill",
    ])

    private static func withoutArtworkDuplicates(_ icons: [String]) -> [String] {
        var seen = Set<String>()
        return icons.filter { seen.insert(RolynArtworkMap.assetBySymbol[$0] ?? $0).inserted }
    }

    static let colors: [UInt32] = [
        0xFFC432, 0xF0A73C, 0xE8734A, 0xD9534F, 0xE0559B,
        0xA463D8, 0x6B6BE0, 0x1D6FE8, 0x3B9FE0, 0x2FB8B0,
        0x2FA84C, 0x7CB342, 0x8D8D93, 0x6E6E73, 0x8B5E3C,
    ]

    struct CategoryTemplate: Hashable, Identifiable {
        var id: String { "\(kind.rawValue)-\(parentName ?? "root")-\(name)" }
        var name: String
        var icon: String
        var colorHex: UInt32
        var kind: CategoryKind
        var parentName: String? = nil
    }

    struct CategoryGroupTemplate: Hashable, Identifiable {
        var id: String { "\(kind.rawValue)-\(name)" }
        var name: String
        var icon: String
        var colorHex: UInt32
        var kind: CategoryKind
        var children: [CategoryTemplate]

        var parent: CategoryTemplate {
            .init(name: name, icon: icon, colorHex: colorHex, kind: kind)
        }
    }

    private static func child(
        _ name: String,
        icon: String,
        color: UInt32,
        kind: CategoryKind,
        parent: String
    ) -> CategoryTemplate {
        .init(name: name, icon: icon, colorHex: color, kind: kind, parentName: parent)
    }

    static let expenseCategoryGroups: [CategoryGroupTemplate] = [
        .init(name: "Home", icon: "house.fill", colorHex: 0xE8734A, kind: .expense, children: [
            child("Rent", icon: "house.fill", color: 0xE8734A, kind: .expense, parent: "Home"),
            child("Utilities", icon: "bolt.fill", color: 0xF0A73C, kind: .expense, parent: "Home"),
            child("Maintenance", icon: "wrench.and.screwdriver.fill", color: 0x8B5E3C, kind: .expense, parent: "Home"),
            child("Furniture & Decor", icon: "sofa.fill", color: 0xA463D8, kind: .expense, parent: "Home"),
        ]),
        .init(name: "Food & Drinks", icon: "fork.knife", colorHex: 0xFFC432, kind: .expense, children: [
            child("Groceries", icon: "cart.fill", color: 0x7CB342, kind: .expense, parent: "Food & Drinks"),
            child("Restaurants", icon: "fork.knife", color: 0xFFC432, kind: .expense, parent: "Food & Drinks"),
            child("Delivery", icon: "takeoutbag.and.cup.and.straw.fill", color: 0xF0A73C, kind: .expense, parent: "Food & Drinks"),
            child("Coffee", icon: "cup.and.saucer.fill", color: 0x8B5E3C, kind: .expense, parent: "Food & Drinks"),
        ]),
        .init(name: "Transport", icon: "tram.fill", colorHex: 0x1D6FE8, kind: .expense, children: [
            child("Public Transport", icon: "tram.fill", color: 0x1D6FE8, kind: .expense, parent: "Transport"),
            child("Taxi", icon: "car.side.fill", color: 0x3B9FE0, kind: .expense, parent: "Transport"),
            child("Fuel", icon: "fuelpump.fill", color: 0xF0A73C, kind: .expense, parent: "Transport"),
            child("Parking", icon: "parkingsign.circle.fill", color: 0x6B6BE0, kind: .expense, parent: "Transport"),
            child("Car", icon: "car.fill", color: 0x6E6E73, kind: .expense, parent: "Transport"),
        ]),
        .init(name: "Financial Services", icon: "building.columns.fill", colorHex: 0x6B6BE0, kind: .expense, children: [
            child("Banking", icon: "building.columns.fill", color: 0x6B6BE0, kind: .expense, parent: "Financial Services"),
            child("Payment Services", icon: "creditcard.fill", color: 0x3B9FE0, kind: .expense, parent: "Financial Services"),
            child("Bank Fees", icon: "percent", color: 0x8D8D93, kind: .expense, parent: "Financial Services"),
        ]),
        .init(name: "Subscriptions", icon: "repeat.circle.fill", colorHex: 0x8D8D93, kind: .expense, children: [
            child("Streaming", icon: "play.rectangle.fill", color: 0xD9534F, kind: .expense, parent: "Subscriptions"),
            child("Apps & Software", icon: "app.fill", color: 0x6B6BE0, kind: .expense, parent: "Subscriptions"),
            child("Phone & Internet", icon: "wifi", color: 0x3B9FE0, kind: .expense, parent: "Subscriptions"),
            child("Memberships", icon: "person.crop.circle.badge.checkmark", color: 0x2FB8B0, kind: .expense, parent: "Subscriptions"),
        ]),
        .init(name: "Fashion", icon: "tshirt.fill", colorHex: 0xE0559B, kind: .expense, children: [
            child("Clothing", icon: "tshirt.fill", color: 0xE0559B, kind: .expense, parent: "Fashion"),
            child("Sneakers & Shoes", icon: "shoe.fill", color: 0x8D8D93, kind: .expense, parent: "Fashion"),
            child("Accessories", icon: "handbag.fill", color: 0xA463D8, kind: .expense, parent: "Fashion"),
        ]),
        .init(name: "Health & Wellness", icon: "cross.case.fill", colorHex: 0xD9534F, kind: .expense, children: [
            child("Healthcare", icon: "cross.case.fill", color: 0xD9534F, kind: .expense, parent: "Health & Wellness"),
            child("Pharmacy", icon: "pills.fill", color: 0x2FA84C, kind: .expense, parent: "Health & Wellness"),
            child("Dental", icon: "mouth.fill", color: 0x3B9FE0, kind: .expense, parent: "Health & Wellness"),
            child("Fitness", icon: "dumbbell.fill", color: 0x2FB8B0, kind: .expense, parent: "Health & Wellness"),
        ]),
        .init(name: "Family", icon: "person.2.fill", colorHex: 0x6B6BE0, kind: .expense, children: [
            child("Children", icon: "figure.and.child.holdinghands", color: 0x6B6BE0, kind: .expense, parent: "Family"),
            child("Childcare", icon: "heart.fill", color: 0xE0559B, kind: .expense, parent: "Family"),
            child("Education", icon: "graduationcap.fill", color: 0x1D6FE8, kind: .expense, parent: "Family"),
            child("Family Support", icon: "person.2.fill", color: 0xA463D8, kind: .expense, parent: "Family"),
        ]),
        .init(name: "Pets", icon: "pawprint.fill", colorHex: 0x8B5E3C, kind: .expense, children: [
            child("Pet Food", icon: "fish.fill", color: 0xF0A73C, kind: .expense, parent: "Pets"),
            child("Veterinary", icon: "cross.case.fill", color: 0xD9534F, kind: .expense, parent: "Pets"),
            child("Grooming", icon: "scissors", color: 0x2FB8B0, kind: .expense, parent: "Pets"),
            child("Pet Supplies", icon: "pawprint.fill", color: 0x8B5E3C, kind: .expense, parent: "Pets"),
        ]),
        .init(name: "Gifts & Giving", icon: "gift.fill", colorHex: 0xE0559B, kind: .expense, children: [
            child("Presents", icon: "gift.fill", color: 0xE0559B, kind: .expense, parent: "Gifts & Giving"),
            child("Donations", icon: "heart.fill", color: 0xD9534F, kind: .expense, parent: "Gifts & Giving"),
            child("Charity", icon: "heart.circle.fill", color: 0xA463D8, kind: .expense, parent: "Gifts & Giving"),
        ]),
    ]

    static let incomeCategoryGroups: [CategoryGroupTemplate] = [
        .init(name: "Salary & Work", icon: "briefcase.fill", colorHex: 0x2FA84C, kind: .income, children: [
            child("Paycheck", icon: "banknote.fill", color: 0x2FA84C, kind: .income, parent: "Salary & Work"),
            child("Part-Time", icon: "briefcase.fill", color: 0x8B5E3C, kind: .income, parent: "Salary & Work"),
            child("Tips", icon: "dollarsign.circle.fill", color: 0x8D8D93, kind: .income, parent: "Salary & Work"),
            child("Bonus", icon: "star.fill", color: 0xFFC432, kind: .income, parent: "Salary & Work"),
        ]),
        .init(name: "Investments", icon: "chart.line.uptrend.xyaxis", colorHex: 0x2FB8B0, kind: .income, children: [
            child("Dividends", icon: "chart.bar.fill", color: 0x2FA84C, kind: .income, parent: "Investments"),
            child("Interest", icon: "percent", color: 0x3B9FE0, kind: .income, parent: "Investments"),
            child("Capital Gains", icon: "chart.line.uptrend.xyaxis", color: 0x2FB8B0, kind: .income, parent: "Investments"),
        ]),
        .init(name: "Other Income", icon: "dollarsign.circle.fill", colorHex: 0x7CB342, kind: .income, children: [
            child("Allowance", icon: "dollarsign.circle.fill", color: 0x7CB342, kind: .income, parent: "Other Income"),
            child("Gifts Received", icon: "gift.fill", color: 0xE0559B, kind: .income, parent: "Other Income"),
            child("Refunds", icon: "arrow.uturn.backward.circle.fill", color: 0x3B9FE0, kind: .income, parent: "Other Income"),
            child("Cashback", icon: "creditcard.fill", color: 0x2FA84C, kind: .income, parent: "Other Income"),
        ]),
    ]

    static let expenseCategoryTemplates = expenseCategoryGroups.map(\.parent)
    static let incomeCategoryTemplates = incomeCategoryGroups.map(\.parent)

    static let categoryTemplates: [CategoryTemplate] =
        (expenseCategoryGroups + incomeCategoryGroups).flatMap { [$0.parent] + $0.children }

    static func categoryGroups(for kind: CategoryKind) -> [CategoryGroupTemplate] {
        switch kind {
        case .expense: expenseCategoryGroups
        case .income: incomeCategoryGroups
        case .both: []
        }
    }

    static func suggestedCategoryTemplates(for kind: CategoryKind) -> [CategoryTemplate] {
        categoryGroups(for: kind).flatMap { [$0.parent] + $0.children }
    }
}
