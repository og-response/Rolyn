import UIKit
import CoreText

// Runs off the main actor: a PDF of a few thousand operations is a few hundred pages.
enum TransactionPDFExporter {
    enum ExportError: Error { case textDoesNotFit }

    static func makePDF(
        transactions: [Transaction], accounts: [Account], categories: [Category], custom: Bool,
        scopeTitle: String = "All workspaces"
    ) throws -> Data {
        let accountsById = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let categoriesById = Dictionary(categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let content = NSMutableAttributedString(string: "")
        func append(_ text: String, bold: Bool = false) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacing = 5
            paragraph.lineSpacing = 2
            content.append(NSAttributedString(string: text + "\n", attributes: [
                .font: bold ? UIFont.boldSystemFont(ofSize: 11) : UIFont.systemFont(ofSize: 10),
                .foregroundColor: UIColor.black,
                .paragraphStyle: paragraph,
            ]))
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "d MMM yyyy, HH:mm"
        let count = transactions.count == 1 ? "1 operation" : "\(transactions.count) operations"
        append("\(scopeTitle) · All dates · \(count)", bold: true)
        append("Amounts are in each operation's own currency. Times are in \(TimeZone.current.identifier).\n")
        for tx in transactions.sorted(by: { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }) {
            let kind: String
            switch tx.kind {
            case .expense: kind = "Expense"
            case .income: kind = "Income"
            case .transfer: kind = "Transfer"
            case .adjustment: kind = "Balance adjustment"
            }
            let merchant = tx.originalMerchantName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let sign = switch tx.kind {
            case .expense: "-"
            case .income: "+"
            case .transfer: ""
            case .adjustment: tx.money.isNegative ? "" : "+"
            }
            append("\(formatter.string(from: tx.date))  |  \(kind)  |  \(sign)\(TransactionExporter.amountString(tx.money)) \(tx.money.currency.code)", bold: true)
            if let merchant, !merchant.isEmpty { append("Merchant: \(merchant)") }
            append("Account: \(accountsById[tx.accountId]?.name ?? "Unknown account")")
            if case .transfer(let destination) = tx.kind {
                append("Destination: \(accountsById[destination]?.name ?? "Unknown account")")
                if let received = tx.received {
                    append("Received: \(TransactionExporter.amountString(received)) \(received.currency.code)")
                }
            }
            let path = TransactionExporter.categoryPath(for: tx, categories: categoriesById)
            if tx.kind != .adjustment { append("Category: \(path.parent.isEmpty ? "Uncategorized" : path.parent)   |   Subcategory: \(path.child.isEmpty ? "None" : path.child)") }
            if !tx.comment.isEmpty { append("Comment: \(tx.comment)") }
            if tx.needsReview { append("Needs review: Yes") }
            if custom {
                append("Operation ID: \(tx.id.uuidString)")
                append("Category ID: \(tx.categoryId?.uuidString ?? "None")\nSubcategory ID: \(tx.subcategoryId?.uuidString ?? "None")")
                append("Classification: \(tx.categorizationSource.rawValue) / \(tx.categorizationConfidence)")
            }
            append("")
        }
        if custom {
            append("Category catalog (including unused categories)", bold: true)
            for category in categories.sorted(by: { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }) {
                let parent = category.parentId.flatMap { categoriesById[$0]?.name }
                append(parent.map { "\($0) > \(category.name)" } ?? category.name, bold: true)
                append("ID: \(category.id.uuidString)\nParent ID: \(category.parentId?.uuidString ?? "None")")
            }
        }

        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "Rolyn operations", kCGPDFContextCreator as String: "Rolyn"]
        let renderer = UIGraphicsPDFRenderer(bounds: bounds, format: format)
        let framesetter = CTFramesetterCreateWithAttributedString(content)
        var didFail = false
        let data = renderer.pdfData { rendererContext in
            var offset = 0
            var page = 0
            while offset < content.length {
                rendererContext.beginPage()
                page += 1
                let context = rendererContext.cgContext
                context.textMatrix = .identity
                context.textPosition = .zero
                (custom ? "Rolyn — Detailed export" : "Rolyn — Operations").draw(
                    in: CGRect(x: 36, y: 30, width: 523, height: 30), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 20), .foregroundColor: UIColor.black]
                )
                "Page \(page)".draw(at: CGPoint(x: 36, y: 811), withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.darkGray])
                context.saveGState()
                context.textMatrix = .identity
                context.translateBy(x: 0, y: bounds.height)
                context.scaleBy(x: 1, y: -1)
                let path = CGPath(rect: CGRect(x: 36, y: 48, width: 523, height: 718), transform: nil)
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
                let visible = CTFrameGetVisibleStringRange(frame)
                guard visible.length > 0 else { didFail = true; context.restoreGState(); break }
                CTFrameDraw(frame, context)
                context.restoreGState()
                offset += visible.length
            }
        }
        if didFail { throw ExportError.textDoesNotFit }
        return data
    }
}
