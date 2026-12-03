import StoreKit

enum RecordingEntitlement: Equatable {
    case none
    case monthly
    case unlock
    case both

    static func resolve(hasUnlock: Bool, hasMonthly: Bool) -> RecordingEntitlement {
        if hasUnlock && hasMonthly { return .both }
        if hasUnlock { return .unlock }
        if hasMonthly { return .monthly }
        return .none
    }
}

@MainActor
final class PurchaseStore: ObservableObject {
    static let unlockID = "com.teleprompter.mvp.unlock"
    static let monthlyID = "com.teleprompter.mvp.monthly"

    @Published private(set) var unlockProduct: Product?
    @Published private(set) var monthlyProduct: Product?
    @Published private(set) var isUnlocked = false
    @Published private(set) var entitlement: RecordingEntitlement = .none
    @Published private(set) var entitlementReady = false
    @Published var statusMessage: String?

    private var updatesTask: Task<Void, Never>?

    /// Tests pass false so the app launch does not talk to StoreKit before the test session exists.
    init(autostart: Bool = true) {
        if autostart {
            start()
        }
    }

    func start() {
        guard updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            await self?.listenForUpdates()
        }
        Task { await refresh() }
    }

    func refresh() async {
        await loadProducts()
        await refreshEntitlements()
    }

    func loadProducts() async {
        do {
            let products = try await Product.products(for: [Self.unlockID, Self.monthlyID])
            unlockProduct = products.first { $0.id == Self.unlockID }
            monthlyProduct = products.first { $0.id == Self.monthlyID }
            if unlockProduct == nil || monthlyProduct == nil {
                statusMessage = "The purchases could not be loaded."
            } else if statusMessage == "The purchases could not be loaded." {
                statusMessage = nil
            }
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func refreshEntitlements() async {
        var hasUnlock = false
        var hasMonthly = false
        var originalTransactionID: UInt64?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            guard transaction.revocationDate == nil else { continue }
            if let expiration = transaction.expirationDate, expiration <= Date() {
                continue
            }
            if transaction.productID == Self.unlockID {
                hasUnlock = true
                originalTransactionID = originalTransactionID ?? transaction.originalID
            }
            if transaction.productID == Self.monthlyID {
                hasMonthly = true
                if originalTransactionID == nil {
                    originalTransactionID = transaction.originalID
                }
            }
        }
        entitlement = RecordingEntitlement.resolve(hasUnlock: hasUnlock, hasMonthly: hasMonthly)
        isUnlocked = entitlement != .none
        entitlementReady = true
        Analytics.setSubscriptionStatus(entitlement, originalTransactionID: originalTransactionID)
    }

    func purchase(_ product: Product) async -> Bool {
        statusMessage = nil
        let period = Analytics.period(for: product)
        Analytics.purchaseStarted(productID: product.id, period: period)
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    statusMessage = "The purchase could not be verified."
                    Analytics.purchaseFailed(productID: product.id, reason: "unverified")
                    return false
                }
                await transaction.finish()
                await refreshEntitlements()
                Analytics.purchaseCompleted(productID: product.id, period: period)
                if Analytics.isIntroductoryTrial(product: product, transaction: transaction) {
                    Analytics.trialStarted(productID: product.id, period: period)
                }
                return isUnlocked
            case .userCancelled:
                Analytics.purchaseCancelled(productID: product.id)
                return false
            case .pending:
                statusMessage = "The purchase is waiting for approval."
                Analytics.purchaseFailed(productID: product.id, reason: "pending")
                return false
            @unknown default:
                statusMessage = "The purchase could not be completed."
                Analytics.purchaseFailed(productID: product.id, reason: "unknown")
                return false
            }
        } catch {
            statusMessage = error.localizedDescription
            Analytics.purchaseFailed(productID: product.id, reason: "error")
            return false
        }
    }

    func restore() async -> Bool {
        statusMessage = nil
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            if isUnlocked {
                Analytics.restorePurchases(foundPurchase: true)
                return true
            }
            statusMessage = "No purchase was found."
            Analytics.restorePurchases(foundPurchase: false)
            return false
        } catch {
            statusMessage = error.localizedDescription
            Analytics.restorePurchases(foundPurchase: false)
            return false
        }
    }

    private func listenForUpdates() async {
        for await result in Transaction.updates {
            guard case .verified(let transaction) = result else { continue }
            await transaction.finish()
            await refreshEntitlements()
        }
    }
}
