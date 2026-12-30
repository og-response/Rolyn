import Foundation

/// Fixed-literal UUIDs for the built-in taxonomy — the strings are compile-time
/// constants, so the force-unwrap can't fail.
private func uuid(_ value: String) -> UUID { UUID(uuidString: value)! }

/// Stable built-in taxonomy. Names are display values; `key` and UUID are the identity.
enum CategorySeed {
    enum ID {
        static let food = uuid("10000000-0000-0000-0000-000000000001")
        static let groceries = uuid("10000000-0000-0000-0000-000000000002")
        static let restaurants = uuid("10000000-0000-0000-0000-000000000003")
        static let coffee = uuid("10000000-0000-0000-0000-000000000004")
        static let delivery = uuid("10000000-0000-0000-0000-000000000005")

        static let shopping = uuid("20000000-0000-0000-0000-000000000001")
        static let clothing = uuid("20000000-0000-0000-0000-000000000002")
        static let electronics = uuid("20000000-0000-0000-0000-000000000003")
        static let shoppingHome = uuid("20000000-0000-0000-0000-000000000004")
        static let beauty = uuid("20000000-0000-0000-0000-000000000005")
        static let shoppingOther = uuid("20000000-0000-0000-0000-000000000006")

        static let transport = uuid("30000000-0000-0000-0000-000000000001")
        static let publicTransport = uuid("30000000-0000-0000-0000-000000000002")
        static let taxi = uuid("30000000-0000-0000-0000-000000000003")
        static let fuel = uuid("30000000-0000-0000-0000-000000000004")
        static let parking = uuid("30000000-0000-0000-0000-000000000005")
        static let travel = uuid("30000000-0000-0000-0000-000000000006")

        static let bills = uuid("40000000-0000-0000-0000-000000000001")
        static let rent = uuid("40000000-0000-0000-0000-000000000002")
        static let utilities = uuid("40000000-0000-0000-0000-000000000003")
        static let phoneInternet = uuid("40000000-0000-0000-0000-000000000004")
        static let subscriptions = uuid("40000000-0000-0000-0000-000000000005")
        static let insurance = uuid("40000000-0000-0000-0000-000000000006")

        static let entertainment = uuid("50000000-0000-0000-0000-000000000001")
        static let games = uuid("50000000-0000-0000-0000-000000000002")
        static let movies = uuid("50000000-0000-0000-0000-000000000003")
        static let events = uuid("50000000-0000-0000-0000-000000000004")
        static let hobbies = uuid("50000000-0000-0000-0000-000000000005")

        static let health = uuid("60000000-0000-0000-0000-000000000001")
        static let pharmacy = uuid("60000000-0000-0000-0000-000000000002")
        static let doctor = uuid("60000000-0000-0000-0000-000000000003")
        static let fitness = uuid("60000000-0000-0000-0000-000000000004")

        static let income = uuid("70000000-0000-0000-0000-000000000001")
        static let salary = uuid("70000000-0000-0000-0000-000000000002")
        static let refund = uuid("70000000-0000-0000-0000-000000000003")
        static let incomeTransfer = uuid("70000000-0000-0000-0000-000000000004")
        static let otherIncome = uuid("70000000-0000-0000-0000-000000000005")

        static let transfers = uuid("80000000-0000-0000-0000-000000000001")
        static let betweenMyAccounts = uuid("80000000-0000-0000-0000-000000000002")
        static let toOthers = uuid("80000000-0000-0000-0000-000000000003")

        static let other = uuid("90000000-0000-0000-0000-000000000001")
    }

    static let categories: [Category] = {
        var result: [Category] = []
        func root(_ id: UUID, _ key: String, _ name: String, _ icon: String, _ color: UInt32,
                  _ order: Int, kind: CategoryKind = .expense) {
            result.append(Category(id: id, name: name, icon: icon, colorHex: color,
                                   key: key, sortOrder: order, kind: kind))
        }
        func child(_ id: UUID, _ key: String, _ name: String, _ icon: String, _ parent: UUID,
                   _ order: Int, kind: CategoryKind = .expense) {
            let color = result.first(where: { $0.id == parent })?.colorHex ?? 0x8E8E93
            result.append(Category(id: id, name: name, icon: icon, colorHex: color,
                                   parentId: parent, key: key, sortOrder: order, kind: kind))
        }

        root(ID.food, "category.food", "Food", "fork.knife", 0xFFC432, 10)
        child(ID.groceries, "subcategory.food.groceries", "Groceries", "cart.fill", ID.food, 0)
        child(ID.restaurants, "subcategory.food.restaurants", "Restaurants", "fork.knife", ID.food, 1)
        child(ID.coffee, "subcategory.food.coffee", "Coffee", "cup.and.saucer.fill", ID.food, 2)
        child(ID.delivery, "subcategory.food.delivery", "Delivery", "takeoutbag.and.cup.and.straw.fill", ID.food, 3)

        root(ID.shopping, "category.shopping", "Shopping", "bag.fill", 0xE0559B, 20)
        child(ID.clothing, "subcategory.shopping.clothing", "Clothing", "tshirt.fill", ID.shopping, 0)
        child(ID.electronics, "subcategory.shopping.electronics", "Electronics", "desktopcomputer", ID.shopping, 1)
        child(ID.shoppingHome, "subcategory.shopping.home", "Home", "sofa.fill", ID.shopping, 2)
        child(ID.beauty, "subcategory.shopping.beauty", "Beauty", "sparkles", ID.shopping, 3)
        child(ID.shoppingOther, "subcategory.shopping.other", "Other", "bag.fill", ID.shopping, 4)

        root(ID.transport, "category.transport", "Transport", "tram.fill", 0x1D6FE8, 30)
        child(ID.publicTransport, "subcategory.transport.public", "Public Transport", "tram.fill", ID.transport, 0)
        child(ID.taxi, "subcategory.transport.taxi", "Taxi", "car.side.fill", ID.transport, 1)
        child(ID.fuel, "subcategory.transport.fuel", "Fuel", "fuelpump.fill", ID.transport, 2)
        child(ID.parking, "subcategory.transport.parking", "Parking", "parkingsign.circle.fill", ID.transport, 3)
        child(ID.travel, "subcategory.transport.travel", "Travel", "airplane", ID.transport, 4)

        root(ID.bills, "category.bills", "Bills", "doc.text.fill", 0x6B6BE0, 40)
        child(ID.rent, "subcategory.bills.rent", "Rent", "house.fill", ID.bills, 0)
        child(ID.utilities, "subcategory.bills.utilities", "Utilities", "bolt.fill", ID.bills, 1)
        child(ID.phoneInternet, "subcategory.bills.phone-internet", "Phone & Internet", "wifi", ID.bills, 2)
        child(ID.subscriptions, "subcategory.bills.subscriptions", "Subscriptions", "repeat.circle.fill", ID.bills, 3)
        child(ID.insurance, "subcategory.bills.insurance", "Insurance", "shield.fill", ID.bills, 4)

        root(ID.entertainment, "category.entertainment", "Entertainment", "gamecontroller.fill", 0xA463D8, 50)
        child(ID.games, "subcategory.entertainment.games", "Games", "gamecontroller.fill", ID.entertainment, 0)
        child(ID.movies, "subcategory.entertainment.movies", "Movies", "film.fill", ID.entertainment, 1)
        child(ID.events, "subcategory.entertainment.events", "Events", "ticket.fill", ID.entertainment, 2)
        child(ID.hobbies, "subcategory.entertainment.hobbies", "Hobbies", "star.fill", ID.entertainment, 3)

        root(ID.health, "category.health", "Health", "cross.case.fill", 0xD9534F, 60)
        child(ID.pharmacy, "subcategory.health.pharmacy", "Pharmacy", "pills.fill", ID.health, 0)
        child(ID.doctor, "subcategory.health.doctor", "Doctor", "stethoscope", ID.health, 1)
        child(ID.fitness, "subcategory.health.fitness", "Fitness", "dumbbell.fill", ID.health, 2)

        root(ID.income, "category.income", "Income", "banknote.fill", 0x2FA84C, 70, kind: .income)
        child(ID.salary, "subcategory.income.salary", "Salary", "briefcase.fill", ID.income, 0, kind: .income)
        child(ID.refund, "subcategory.income.refund", "Refund", "arrow.uturn.backward.circle.fill", ID.income, 1, kind: .income)
        child(ID.incomeTransfer, "subcategory.income.transfer", "Transfer", "arrow.down.left", ID.income, 2, kind: .income)
        child(ID.otherIncome, "subcategory.income.other", "Other Income", "dollarsign.circle.fill", ID.income, 3, kind: .income)

        root(ID.transfers, "category.transfers", "Transfers", "arrow.left.arrow.right", 0x2FB8B0, 80, kind: .both)
        child(ID.betweenMyAccounts, "subcategory.transfers.own", "Between My Accounts", "arrow.left.arrow.right", ID.transfers, 0, kind: .both)
        child(ID.toOthers, "subcategory.transfers.others", "To Others", "arrow.up.right", ID.transfers, 1, kind: .both)
        root(ID.other, "category.other", "Other", "ellipsis.circle.fill", 0x8E8E93, 90, kind: .both)
        return result
    }()

    static let ids: Set<UUID> = Set(categories.map(\.id))
}

enum MerchantSeed {
    enum ID {
        static let zara = uuid("a0000000-0000-0000-0000-000000000001")
        static let zaraHome = uuid("a0000000-0000-0000-0000-000000000002")
        static let hm = uuid("a0000000-0000-0000-0000-000000000003")
        static let reserved = uuid("a0000000-0000-0000-0000-000000000004")
        static let bershka = uuid("a0000000-0000-0000-0000-000000000005")
        static let pullBear = uuid("a0000000-0000-0000-0000-000000000006")
        static let apple = uuid("a0000000-0000-0000-0000-000000000007")
        static let mediaMarkt = uuid("a0000000-0000-0000-0000-000000000008")
        static let ikea = uuid("a0000000-0000-0000-0000-000000000009")
        static let starbucks = uuid("a0000000-0000-0000-0000-000000000010")
        static let mcdonalds = uuid("a0000000-0000-0000-0000-000000000011")
        static let uber = uuid("a0000000-0000-0000-0000-000000000012")
        static let bolt = uuid("a0000000-0000-0000-0000-000000000013")
        static let spotify = uuid("a0000000-0000-0000-0000-000000000014")
        static let netflix = uuid("a0000000-0000-0000-0000-000000000015")
        static let glovo = uuid("a0000000-0000-0000-0000-000000000016")
        static let biedronka = uuid("a0000000-0000-0000-0000-000000000017")
        static let zabka = uuid("a0000000-0000-0000-0000-000000000018")
        static let lidl = uuid("a0000000-0000-0000-0000-000000000019")
        static let rossmann = uuid("a0000000-0000-0000-0000-000000000020")
        static let carrefour = uuid("a0000000-0000-0000-0000-000000000021")
        static let orlen = uuid("a0000000-0000-0000-0000-000000000022")
        static let kfc = uuid("a0000000-0000-0000-0000-000000000023")
    }

    static let definitions: [KnownMerchantCategory] = [
        item(ID.zara, "Zara", ["zara", "zara polska", "zara.com"], CategorySeed.ID.shopping, CategorySeed.ID.clothing),
        item(ID.zaraHome, "Zara Home", ["zara home"], CategorySeed.ID.shopping, CategorySeed.ID.shoppingHome),
        item(ID.hm, "H&M", ["h&m", "hm", "hennes mauritz"], CategorySeed.ID.shopping, CategorySeed.ID.clothing),
        item(ID.reserved, "Reserved", ["reserved"], CategorySeed.ID.shopping, CategorySeed.ID.clothing),
        item(ID.bershka, "Bershka", ["bershka"], CategorySeed.ID.shopping, CategorySeed.ID.clothing),
        item(ID.pullBear, "Pull&Bear", ["pull&bear", "pull and bear", "pullbear"], CategorySeed.ID.shopping, CategorySeed.ID.clothing),
        item(ID.apple, "Apple", ["apple", "apple.com", "apple store"], CategorySeed.ID.shopping, CategorySeed.ID.electronics),
        item(ID.mediaMarkt, "Media Markt", ["media markt", "mediamarkt"], CategorySeed.ID.shopping, CategorySeed.ID.electronics),
        item(ID.ikea, "IKEA", ["ikea"], CategorySeed.ID.shopping, CategorySeed.ID.shoppingHome),
        item(ID.starbucks, "Starbucks", ["starbucks", "pl sbx"], CategorySeed.ID.food, CategorySeed.ID.coffee),
        item(ID.mcdonalds, "McDonald's", ["mcdonalds", "mcdonald's", "mcdonald"], CategorySeed.ID.food, CategorySeed.ID.restaurants),
        item(ID.uber, "Uber", ["uber trip", "uber", "ubr pending"], CategorySeed.ID.transport, CategorySeed.ID.taxi),
        item(ID.bolt, "Bolt", ["bolt"], CategorySeed.ID.transport, CategorySeed.ID.taxi),
        item(ID.spotify, "Spotify", ["spotify"], CategorySeed.ID.bills, CategorySeed.ID.subscriptions),
        item(ID.netflix, "Netflix", ["netflix"], CategorySeed.ID.bills, CategorySeed.ID.subscriptions),
        item(ID.glovo, "Glovo", ["glovo", "glovoapp", "glovo app"], CategorySeed.ID.food, CategorySeed.ID.delivery),
        item(ID.biedronka, "Biedronka", ["biedronka"], CategorySeed.ID.food, CategorySeed.ID.groceries),
        item(ID.zabka, "Żabka", ["zabka", "żabka"], CategorySeed.ID.food, CategorySeed.ID.groceries),
        item(ID.lidl, "Lidl", ["lidl"], CategorySeed.ID.food, CategorySeed.ID.groceries),
        item(ID.rossmann, "Rossmann", ["rossmann"], CategorySeed.ID.health, CategorySeed.ID.pharmacy),
        item(ID.carrefour, "Carrefour", ["carrefour"], CategorySeed.ID.food, CategorySeed.ID.groceries),
        item(ID.orlen, "Orlen", ["orlen"], CategorySeed.ID.transport, CategorySeed.ID.fuel),
        item(ID.kfc, "KFC", ["kfc"], CategorySeed.ID.food, CategorySeed.ID.restaurants),
    ]

    private static func item(_ id: UUID, _ name: String, _ aliases: [String],
                             _ category: UUID, _ subcategory: UUID) -> KnownMerchantCategory {
        KnownMerchantCategory(merchant: Merchant(id: id, canonicalName: name, aliases: aliases),
                              categoryId: category, subcategoryId: subcategory)
    }
}

extension CategorizationTaxonomy {
    static let Rolyn = CategorizationTaxonomy(
        other: CategorySeed.ID.other,
        income: CategorySeed.ID.income,
        salary: CategorySeed.ID.salary,
        refund: CategorySeed.ID.refund,
        incomeTransfer: CategorySeed.ID.incomeTransfer,
        otherIncome: CategorySeed.ID.otherIncome,
        transfers: CategorySeed.ID.transfers,
        betweenMyAccounts: CategorySeed.ID.betweenMyAccounts,
        food: CategorySeed.ID.food,
        groceries: CategorySeed.ID.groceries,
        restaurants: CategorySeed.ID.restaurants,
        coffee: CategorySeed.ID.coffee,
        delivery: CategorySeed.ID.delivery,
        transport: CategorySeed.ID.transport,
        publicTransport: CategorySeed.ID.publicTransport,
        taxi: CategorySeed.ID.taxi,
        fuel: CategorySeed.ID.fuel,
        parking: CategorySeed.ID.parking,
        travel: CategorySeed.ID.travel,
        bills: CategorySeed.ID.bills,
        utilities: CategorySeed.ID.utilities,
        phoneInternet: CategorySeed.ID.phoneInternet,
        subscriptions: CategorySeed.ID.subscriptions,
        health: CategorySeed.ID.health,
        pharmacy: CategorySeed.ID.pharmacy,
        fitness: CategorySeed.ID.fitness,
        entertainment: CategorySeed.ID.entertainment,
        movies: CategorySeed.ID.movies
    )
}

extension TransactionCategorizer {
    static func Rolyn(userRules: [MerchantCategoryRule] = [], categories: [Category]? = nil) -> TransactionCategorizer {
        guard let categories else {
            return TransactionCategorizer(taxonomy: .Rolyn, knownMerchants: MerchantSeed.definitions, userRules: userRules)
        }
        let idsByKey = Dictionary(categories.map { ($0.key, $0.id) }, uniquingKeysWith: { first, _ in first })
        let existingIDs = Set(categories.map(\.id))
        let mapping = Dictionary(keepingFirst: CategorySeed.categories.map { ($0.id, existingIDs.contains($0.id) ? $0.id : idsByKey[$0.key] ?? Category.uncategorizedId) })
        func mapped(_ id: UUID) -> UUID { mapping[id] ?? id }
        var taxonomy = CategorizationTaxonomy.Rolyn
        taxonomy.other = mapped(taxonomy.other)
        taxonomy.income = mapped(taxonomy.income)
        taxonomy.salary = mapped(taxonomy.salary)
        taxonomy.refund = mapped(taxonomy.refund)
        taxonomy.incomeTransfer = mapped(taxonomy.incomeTransfer)
        taxonomy.otherIncome = mapped(taxonomy.otherIncome)
        taxonomy.transfers = mapped(taxonomy.transfers)
        taxonomy.betweenMyAccounts = mapped(taxonomy.betweenMyAccounts)
        taxonomy.food = mapped(taxonomy.food)
        taxonomy.groceries = mapped(taxonomy.groceries)
        taxonomy.restaurants = mapped(taxonomy.restaurants)
        taxonomy.coffee = mapped(taxonomy.coffee)
        taxonomy.delivery = mapped(taxonomy.delivery)
        taxonomy.transport = mapped(taxonomy.transport)
        taxonomy.publicTransport = mapped(taxonomy.publicTransport)
        taxonomy.taxi = mapped(taxonomy.taxi)
        taxonomy.fuel = mapped(taxonomy.fuel)
        taxonomy.parking = mapped(taxonomy.parking)
        taxonomy.travel = mapped(taxonomy.travel)
        taxonomy.bills = mapped(taxonomy.bills)
        taxonomy.utilities = mapped(taxonomy.utilities)
        taxonomy.phoneInternet = mapped(taxonomy.phoneInternet)
        taxonomy.subscriptions = mapped(taxonomy.subscriptions)
        taxonomy.health = mapped(taxonomy.health)
        taxonomy.pharmacy = mapped(taxonomy.pharmacy)
        taxonomy.fitness = mapped(taxonomy.fitness)
        taxonomy.entertainment = mapped(taxonomy.entertainment)
        taxonomy.movies = mapped(taxonomy.movies)
        let known = MerchantSeed.definitions.map { definition in
            KnownMerchantCategory(merchant: definition.merchant, categoryId: mapped(definition.categoryId),
                subcategoryId: definition.subcategoryId.map(mapped).flatMap { $0 == Category.uncategorizedId ? nil : $0 })
        }
        let available = Set(categories.map(\.id))
        return TransactionCategorizer(taxonomy: taxonomy, knownMerchants: known,
                                      userRules: userRules.filter { available.contains($0.categoryId) })
    }
}
