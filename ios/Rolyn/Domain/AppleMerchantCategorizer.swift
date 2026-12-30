import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

enum MerchantAIEnricher {
    static func enrich(_ plan: ImportPlan) async -> ImportPlan {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return await AppleMerchantCategorizer.enrich(plan)
        }
        #endif
        return plan
    }
}

struct MerchantCategoryGuesser: Sendable {
    var guess: @Sendable (_ merchant: String, _ categories: [Category]) async -> Category?

    static let off = MerchantCategoryGuesser { _, _ in nil }

    static let onDevice = MerchantCategoryGuesser { merchant, categories in
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return await AppleCategoryPicker.pick(for: merchant, among: categories)
        }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
enum AppleCategoryPicker {
    private static let noneLabel = "None of these"
    // A Wallet automation has seconds to finish, and a cold model load took about 6 s.
    private static let timeout = Duration.seconds(10)
    private static let notForPurchases: Set<String> = ["category.transfers", "category.other"]

    static func pick(for merchant: String, among categories: [Category]) async -> Category? {
        let model = SystemLanguageModel.default
        let name = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard model.isAvailable, !name.isEmpty else { return nil }
        let labels = choices(categories)
        guard !labels.isEmpty else { return nil }

        let choice = DynamicGenerationSchema(name: "CategoryChoice", anyOf: [noneLabel] + labels.keys.sorted())
        let root = DynamicGenerationSchema(name: "Pick", properties: [
            DynamicGenerationSchema.Property(
                name: "business",
                description: "What this merchant is and sells, in a few words, or unknown",
                schema: DynamicGenerationSchema(type: String.self)
            ),
            DynamicGenerationSchema.Property(name: "category", schema: choice),
        ])
        guard let schema = try? GenerationSchema(root: root, dependencies: []) else { return nil }

        let label = await withTaskGroup(of: String?.self) { group in
            group.addTask {
                let session = LanguageModelSession(model: model, instructions: """
                    You sort card payments into the user's own expense categories.
                    First say what the merchant is, then pick the category where a purchase there belongs.
                    "Parent › Child" is a subcategory; prefer the most specific one that fits.
                    A category named after a particular shop fits only that shop.
                    Pick "\(noneLabel)" for a person's name, a merchant you do not recognize, or when nothing clearly fits.
                    """)
                let response = try? await session.respond(
                    to: "Merchant: \(name)", schema: schema, options: GenerationOptions(sampling: .greedy)
                )
                return try? response?.content.value(String.self, forProperty: "category")
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        return label.flatMap { labels[$0] }
    }

    static func choices(_ categories: [Category]) -> [String: Category] {
        let byId = Dictionary(categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var labels: [String: Category] = [:]
        func offered(_ category: Category) -> Bool {
            !category.isSystem && category.kind != .income && !notForPurchases.contains(category.key)
        }
        for category in categories where offered(category) {
            if let parentId = category.parentId {
                guard let parent = byId[parentId], offered(parent) else { continue }
                labels["\(parent.name) › \(category.name)"] = category
            } else {
                labels[category.name] = category
            }
        }
        return labels
    }
}

@available(iOS 26.0, *)
enum AppleMerchantCategorizer {
    private static let batchSize = 20
    private static let allowedParents = [
        "Home", "Food & Drinks", "Transport", "Financial Services", "Subscriptions", "Fashion",
        "Health & Wellness", "Family", "Pets", "Gifts & Giving", "Uncategorized",
    ]

    @Generable(description: "Merchant classifications for the supplied numbered bank descriptions.")
    struct BatchResult {
        @Guide(description: "One result for every numbered input, using the same index.", .maximumCount(20))
        var items: [Item]
    }

    @Generable(description: "A conservative classification of one bank transaction description.")
    struct Item {
        @Guide(description: "The integer index copied from the input.", .range(0...19))
        var index: Int

        @Guide(description: "Clean merchant or organization name without terminal IDs, city, date, or payment metadata.")
        var merchantName: String

        @Guide(
            description: "Best parent category. Use Uncategorized for people, bank transfers, ambiguous text, or low confidence.",
            .anyOf([
                "Home", "Food & Drinks", "Transport", "Subscriptions", "Fashion",
                "Financial Services", "Health & Wellness", "Family", "Pets", "Gifts & Giving",
                "Uncategorized",
            ])
        )
        var parentName: String
    }

    static func enrich(_ plan: ImportPlan) async -> ImportPlan {
        let model = SystemLanguageModel.default
        guard model.isAvailable else { return plan }

        let candidates = plan.rows.enumerated().filter { _, row in
            let stillNeedsAI = row.categoryName == nil
                || row.suggestedCategoryParentName == "Uncategorized"
            guard stillNeedsAI,
                  !row.comment.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
            if case .expense = row.kind { return true }
            return false
        }
        guard !candidates.isEmpty else { return plan }

        var uniqueDescriptions: [String] = []
        var seen = Set<String>()
        for (_, row) in candidates where seen.insert(row.comment).inserted {
            uniqueDescriptions.append(row.comment)
        }

        var suggestionsByDescription: [String: MerchantCategorySuggestion] = [:]
        for batchStart in stride(from: 0, to: uniqueDescriptions.count, by: batchSize) {
            let batch = Array(uniqueDescriptions[batchStart..<min(batchStart + batchSize, uniqueDescriptions.count)])
            let numbered = batch.enumerated().map { index, description in
                "\(index): \(description)"
            }.joined(separator: "\n")

            do {
                let session = LanguageModelSession(model: model, instructions: """
                    Classify bank transaction descriptions for a personal expense tracker.
                    Identify only a real merchant or commercial organization. Normalize repeated
                    branches to one brand name. Never use card terminal IDs, store numbers, cities,
                    dates, account numbers, transaction types, or payment metadata in merchantName.
                    Choose exactly one allowed parent category. Use Uncategorized whenever the
                    description is a person, ordinary bank transfer, cash operation, fee, ambiguous,
                    or you are not confident. Preserve recognizable Polish and international spelling.
                    """)
                let response = try await session.respond(
                    to: "Classify every numbered description:\n\(numbered)",
                    generating: BatchResult.self
                )
                for item in response.content.items {
                    guard batch.indices.contains(item.index),
                          allowedParents.contains(item.parentName) else { continue }
                    let name = item.merchantName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard name.count >= 2, name.count <= 60 else { continue }
                    if item.parentName == "Uncategorized" {
                        let existingNames = candidates.compactMap { _, row in
                            row.comment == batch[item.index] ? row.categoryName : nil
                        }
                        guard existingNames.contains(where: {
                            $0.caseInsensitiveCompare(name) != .orderedSame
                        }) else { continue }
                    }
                    suggestionsByDescription[batch[item.index]] = MerchantCategorySuggestion(
                        merchantName: name,
                        parentName: item.parentName
                    )
                }
            } catch {
                continue
            }
        }

        guard !suggestionsByDescription.isEmpty else { return plan }
        var enriched = plan
        enriched.rows = plan.rows.map { row in
            let stillNeedsAI = row.categoryName == nil
                || row.suggestedCategoryParentName == "Uncategorized"
            guard stillNeedsAI,
                  let suggestion = suggestionsByDescription[row.comment] else { return row }
            var updated = row
            updated.categoryName = suggestion.merchantName
            updated.suggestedCategoryParentName = suggestion.parentName
            return updated
        }
        enriched.newCategories = orderedUnique(enriched.rows.flatMap {
            [$0.suggestedCategoryParentName, $0.categoryName].compactMap { $0 }
        })
        return enriched
    }

    private static func orderedUnique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.lowercased()).inserted }
    }
}
#endif
