import Foundation

struct KnownMerchantCategory: Hashable, Sendable {
    var merchant: Merchant
    var categoryId: UUID
    var subcategoryId: UUID?
}
struct CategorizationTaxonomy: Hashable, Sendable {
    var other: UUID
    var income: UUID
    var salary: UUID
    var refund: UUID
    var incomeTransfer: UUID
    var otherIncome: UUID
    var transfers: UUID
    var betweenMyAccounts: UUID
    var food: UUID
    var groceries: UUID
    var restaurants: UUID
    var coffee: UUID
    var delivery: UUID
    var transport: UUID
    var publicTransport: UUID
    var taxi: UUID
    var fuel: UUID
    var parking: UUID
    var travel: UUID
    var bills: UUID
    var utilities: UUID
    var phoneInternet: UUID
    var subscriptions: UUID
    var health: UUID
    var pharmacy: UUID
    var fitness: UUID
    var entertainment: UUID
    var movies: UUID
}

/// Pure, deterministic categorization pipeline. Persistence and UI stay outside this type.
struct TransactionCategorizer: Sendable {
    private let taxonomy: CategorizationTaxonomy
    private let knownByMerchantId: [UUID: KnownMerchantCategory]
    private let userRulesByMerchantId: [UUID: MerchantCategoryRule]
    private let resolver: MerchantResolver
    private let normalizer = MerchantNormalizer()

    init(
        taxonomy: CategorizationTaxonomy,
        knownMerchants: [KnownMerchantCategory],
        userRules: [MerchantCategoryRule] = []
    ) {
        self.taxonomy = taxonomy
        knownByMerchantId = Dictionary(keepingFirst: knownMerchants.map { ($0.merchant.id, $0) })
        userRulesByMerchantId = Dictionary(
            userRules.sorted { $0.createdAt < $1.createdAt }.map { ($0.merchantId, $0) },
            uniquingKeysWith: { _, newest in newest }
        )
        resolver = MerchantResolver(merchants: knownMerchants.map(\.merchant))
    }

    func categorize(transaction input: TransactionCategorizationInput) -> CategorizationResult {
        if case .transfer = input.kind {
            return result(taxonomy.transfers, taxonomy.betweenMyAccounts, .automatic, .high)
        }

        let merchant = resolver.resolve(input.rawMerchantDescription)

        // Explicit order from the product contract.
        if let merchant, let rule = userRulesByMerchantId[merchant.id] {
            return result(rule.categoryId, rule.subcategoryId, .userMerchantRule, .high, merchant)
        }
        if let categoryId = input.transactionOverrideCategoryId {
            return result(categoryId, input.transactionOverrideSubcategoryId,
                          .userTransactionOverride, .high, merchant)
        }

        if case .income = input.kind {
            return categorizeIncome(input, merchant: merchant)
        }

        if let merchant, let known = knownByMerchantId[merchant.id] {
            return result(known.categoryId, known.subcategoryId, .merchantDatabase, .high, merchant)
        }
        if let mcc = input.mcc, let mapped = mccMapping(mcc) {
            return result(mapped.0, mapped.1, .mcc, .medium, merchant)
        }
        if let mapped = keywordMapping(input.rawMerchantDescription) {
            return result(mapped.0, mapped.1, .keyword, .medium, merchant)
        }
        // Hook point for a future on-device/remote classifier. v1 stays deterministic.
        return result(taxonomy.other, nil, .fallback, .low, merchant)
    }

    private func categorizeIncome(_ input: TransactionCategorizationInput, merchant: Merchant?) -> CategorizationResult {
        let text = normalizer.normalize(input.rawMerchantDescription ?? "")
        if containsAny(text, ["salary", "payroll", "wynagrodzenie", "pensja"]) {
            return result(taxonomy.income, taxonomy.salary, .keyword, .medium, merchant)
        }
        if containsAny(text, ["refund", "zwrot", "reversal", "cashback"]) {
            return result(taxonomy.income, taxonomy.refund, .keyword, .medium, merchant)
        }
        if containsAny(text, ["transfer", "przelew"]) {
            return result(taxonomy.income, taxonomy.incomeTransfer, .keyword, .medium, merchant)
        }
        return result(taxonomy.income, taxonomy.otherIncome, .fallback, .low, merchant)
    }

    private func mccMapping(_ mcc: Int) -> (UUID, UUID?)? {
        switch mcc {
        case 5411: (taxonomy.food, taxonomy.groceries)
        case 5812, 5814: (taxonomy.food, taxonomy.restaurants)
        case 4111, 4131: (taxonomy.transport, taxonomy.publicTransport)
        case 4121: (taxonomy.transport, taxonomy.taxi)
        case 5541, 5542: (taxonomy.transport, taxonomy.fuel)
        case 4812, 4814: (taxonomy.bills, taxonomy.phoneInternet)
        case 5912: (taxonomy.health, taxonomy.pharmacy)
        case 7832: (taxonomy.entertainment, taxonomy.movies)
        default: nil
        }
    }

    private func keywordMapping(_ raw: String?) -> (UUID, UUID?)? {
        let text = normalizer.normalize(raw ?? "")
        if containsAny(text, ["grocery", "supermarket", "market", "biedronka", "lidl", "zabka"]) {
            return (taxonomy.food, taxonomy.groceries)
        }
        if containsAny(text, ["restaurant", "restauracja", "pizza", "sushi", "kebab"]) {
            return (taxonomy.food, taxonomy.restaurants)
        }
        if containsAny(text, ["coffee", "cafe", "kawiarnia"]) { return (taxonomy.food, taxonomy.coffee) }
        if containsAny(text, ["delivery", "glovo", "wolt", "pyszne"]) { return (taxonomy.food, taxonomy.delivery) }
        if containsAny(text, ["parking", "parkingowa"]) { return (taxonomy.transport, taxonomy.parking) }
        if containsAny(text, ["train", "rail", "pkp", "flight", "airlines"]) { return (taxonomy.transport, taxonomy.travel) }
        if containsAny(text, ["pharmacy", "apteka"]) { return (taxonomy.health, taxonomy.pharmacy) }
        if containsAny(text, ["gym", "fitness"]) { return (taxonomy.health, taxonomy.fitness) }
        if containsAny(text, ["netflix", "spotify", "subscription"]) { return (taxonomy.bills, taxonomy.subscriptions) }
        if containsAny(text, ["electricity", "energy", "water", "gaz", "utility"]) { return (taxonomy.bills, taxonomy.utilities) }
        return nil
    }

    private func containsAny(_ value: String, _ tokens: [String]) -> Bool {
        tokens.contains { token in
            value == token || value.hasPrefix(token + " ") || value.contains(" " + token + " ")
                || value.hasSuffix(" " + token)
        }
    }

    private func result(
        _ categoryId: UUID,
        _ subcategoryId: UUID?,
        _ source: CategorizationSource,
        _ confidence: CategorizationConfidence,
        _ merchant: Merchant? = nil
    ) -> CategorizationResult {
        CategorizationResult(merchant: merchant, categoryId: categoryId, subcategoryId: subcategoryId,
                             source: source, confidence: confidence)
    }
}
