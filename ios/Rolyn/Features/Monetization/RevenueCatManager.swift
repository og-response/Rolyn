import CloudKit
import Foundation
import Observation
import RevenueCat

@MainActor
@Observable
final class RevenueCatManager: NSObject {
    static let shared = RevenueCatManager()
    static let proEntitlementID = "io_pro"
    static let productIDs = ["lifetime", "yearly", "monthly"]

    private(set) var customerInfo: CustomerInfo?
    private(set) var offering: Offering?
    private(set) var trialEligibleProductIDs: Set<String> = []
    private(set) var isConfigured = false
    private(set) var customerID: String?
    var errorMessage: String?

    private override init() { super.init() }

    func configure() {
        guard !isConfigured, let apiKey = Self.apiKey else { return }
        Purchases.logLevel = .warn
        Purchases.configure(withAPIKey: apiKey)
        isConfigured = true
        customerInfo = Purchases.shared.cachedCustomerInfo

        Purchases.shared.delegate = self
        customerID = Purchases.shared.appUserID
        Task {
            if WorkspaceSharingService.isEnabled {
                await identify(with: CKContainer(identifier: DataStack.cloudKitContainerIdentifier))
            }
            await refresh()
        }
    }

    private func identify(with container: CKContainer) async {
        guard let id = await Self.iCloudUserID(status: { try await container.accountStatus() },
                                               recordName: { try await container.userRecordID().recordName }) else { return }
        do {
            customerInfo = try await Purchases.shared.logIn(id).customerInfo
            customerID = Purchases.shared.appUserID
        } catch {
            customerID = Purchases.shared.appUserID
        }
    }

    nonisolated static func iCloudUserID(status: () async throws -> CKAccountStatus,
                                         recordName: () async throws -> String) async -> String? {
        guard (try? await status()) == .available, let name = try? await recordName(), !name.isEmpty else { return nil }
        return name
    }

    private static var apiKey: String? {
        #if DEBUG
        testAPIKey(Bundle.main.object(forInfoDictionaryKey: "REVENUECAT_TEST_KEY") as? String)
        #else
        releaseAPIKey(Bundle.main.object(forInfoDictionaryKey: "REVENUECAT_API_KEY") as? String)
        #endif
    }

    nonisolated static func testAPIKey(_ value: String?) -> String? {
        guard let value, value.hasPrefix("test_") else { return nil }
        return value
    }

    nonisolated static func releaseAPIKey(_ value: String?) -> String? {
        guard let value, value.hasPrefix("appl_") else { return nil }
        return value
    }

    var hasPro: Bool {
        customerInfo?.entitlements[Self.proEntitlementID]?.isActive == true
    }

    var hasSubscription: Bool {
        customerInfo?.activeSubscriptions.isEmpty == false
    }

    func refresh() async {
        guard isConfigured else { return }
        do {
            async let info = Purchases.shared.customerInfo()
            async let offerings = Purchases.shared.offerings()
            customerInfo = try await info
            offering = try await offerings.current
            await refreshTrialEligibility()
        } catch {
            errorMessage = Self.message(for: error)
            if ProcessInfo.processInfo.arguments.contains("--show-paywall") { errorMessage = "\(error)" }
        }
    }

    private func refreshTrialEligibility() async {
        let ids = offering?.availablePackages
            .filter { $0.storeProduct.introductoryDiscount?.paymentMode == .freeTrial }
            .map(\.storeProduct.productIdentifier) ?? []
        guard !ids.isEmpty else { trialEligibleProductIDs = []; return }
        let result = await Purchases.shared.checkTrialOrIntroDiscountEligibility(productIdentifiers: ids)
        trialEligibleProductIDs = Set(result.filter { $0.value.status == .eligible }.keys)
    }

    func purchase(_ package: Package) async {
        do {
            let result = try await Purchases.shared.purchase(package: package)
            customerInfo = result.customerInfo
        } catch ErrorCode.purchaseCancelledError { return }
        catch {
            errorMessage = Self.message(for: error)
        }
    }

    func restorePurchases() async {
        guard isConfigured else { return }
        do {
            customerInfo = try await Purchases.shared.restorePurchases()
            if !hasPro { errorMessage = "No Rolyn Pro purchase was found for this Apple Account." }
        } catch { errorMessage = Self.message(for: error) }
    }

    nonisolated static func message(for error: Error) -> String {
        switch error as? ErrorCode {
        case .networkError: "Check your internet connection and try again."
        case .purchaseNotAllowedError: "Purchases are not allowed on this device."
        case .paymentPendingError: "Your purchase is waiting for approval. Pro unlocks once it goes through."
        case .productAlreadyPurchasedError: "You already own this. Tap Restore purchases."
        default: "The purchase didn't go through and you weren't charged. Please try again."
        }
    }
}

extension RevenueCatManager: PurchasesDelegate {
    nonisolated func purchases(_ purchases: Purchases, receivedUpdated customerInfo: CustomerInfo) {
        Task { @MainActor in self.customerInfo = customerInfo }
    }
}
