import Foundation

struct LearnedCategory: Equatable, Sendable {
    var categoryId: UUID
    var subcategoryId: UUID?
    var isSettled: Bool
}

enum MerchantCategoryHistory {
    static let depth = 2000

    static func learned(for merchant: String, from history: [Transaction], categories: [Category]) -> LearnedCategory? {
        let normalizer = MerchantNormalizer()
        let needle = normalizer.normalize(merchant)
        guard !needle.isEmpty else { return nil }
        let byId = Dictionary(categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var normalized: [String: String] = [:]
        var picks: [LearnedCategory] = []

        for tx in history.sorted(by: { $0.date > $1.date }) where picks.count < 2 {
            guard case .expense = tx.kind, !tx.needsReview,
                  let categoryId = tx.categoryId, categoryId != Category.uncategorizedId,
                  let root = byId[categoryId], root.parentId == nil,
                  tx.subcategoryId.map({ byId[$0]?.parentId == categoryId }) ?? true else { continue }
            let raw = tx.originalMerchantName ?? tx.comment
            let key = normalized[raw] ?? normalizer.normalize(raw)
            normalized[raw] = key
            if key == needle {
                picks.append(LearnedCategory(categoryId: categoryId, subcategoryId: tx.subcategoryId, isSettled: false))
            }
        }

        guard var latest = picks.first else { return nil }
        latest.isSettled = picks.count == 2 && picks[1] == latest
        return latest
    }
}
