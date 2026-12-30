import UIKit

@MainActor
enum PerformanceKit {
    private static var didPrepareTransactionEntry = false
    private static var textInputPrototype: UITextField?

    static func warmUpAfterFirstFrame() {
        prepareForTransactionEntry()
        prepareDateFormatters()

        // Off the main actor on purpose: parsing the keyword table takes about
        // 10 ms, which is most of a frame. It has no main-thread state, and
        // `static let` makes the race harmless.
        Task.detached(priority: .utility) { EmojiKeywordIndex.warmUp() }
    }

    /// Lists format dates the moment they appear; building the two shared
    /// `DateFormatter`s here keeps that off the first scroll.
    private static func prepareDateFormatters() {
        let now = Date()
        _ = Formatters.shortDate(now)
        _ = Formatters.dayNumber(now)
    }

    /// Everything needed by Add Transaction is prepared as one high-priority,
    /// idempotent unit.
    static func prepareForTransactionEntry() {
        guard !didPrepareTransactionEntry else { return }
        didPrepareTransactionEntry = true

        HapticsEngine.shared.prepare()
        _ = Formatters.money(minor: 0, currency: .pln)
        prepareTextInputView()
    }

    private static func prepareTextInputView() {
        let field = UITextField()
        field.frame = CGRect(x: 0, y: 0, width: 240, height: 44)
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.keyboardType = .default
        field.layoutIfNeeded()
        _ = field.inputAssistantItem
        textInputPrototype = field
    }
}
