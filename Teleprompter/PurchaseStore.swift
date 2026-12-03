import StoreKit

private enum MonthlyEntitlement {
    case active
    case inactive
    case unknown
}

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
    @Published private(set) var isBusy = false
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

    func clearStatusMessage() {
        statusMessage = nil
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
        if monthlyProduct == nil {
            await loadProducts()
        }
        // StoreKit can report no subscription for a moment after launch or
        // purchase, then report the current one. Wait briefly before deciding
        // the account is locked, and stop early once the status is definitive.
        for attempt in 0..<6 {
            let monthly = await applyCurrentEntitlements()
            if isUnlocked || monthly == .inactive || attempt == 5 {
                break
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        entitlementReady = true
    }

    /// Subscription status stays active while subscribed or in a billing grace
    /// period (not during billing retry, expiration, or revocation), even when
    /// a transaction's expiration date has already passed.
    /// `Transaction.currentEntitlements` by itself misses that.
    private func applyCurrentEntitlements() async -> MonthlyEntitlement {
        let monthly = await monthlyEntitlement()
        var hasUnlock = false
        var hasMonthly = monthly == .active
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            guard transaction.revocationDate == nil else { continue }
            if transaction.productID == Self.unlockID {
                hasUnlock = true
            }
            if monthly == .unknown,
               transaction.productID == Self.monthlyID,
               !Self.isPastExpiration(transaction) {
                hasMonthly = true
            }
        }
        entitlement = RecordingEntitlement.resolve(hasUnlock: hasUnlock, hasMonthly: hasMonthly)
        isUnlocked = entitlement != .none
        return monthly
    }

    private func monthlyEntitlement() async -> MonthlyEntitlement {
        guard let subscription = monthlyProduct?.subscription else { return .unknown }
        guard let statuses = try? await subscription.status, !statuses.isEmpty else { return .unknown }
        var sawVerified = false
        for status in statuses {
            guard case .verified(let transaction) = status.transaction else { continue }
            sawVerified = true
            guard transaction.revocationDate == nil else { continue }
            if Self.grantsMonthlyAccess(for: status.state) {
                return .active
            }
        }
        return sawVerified ? .inactive : .unknown
    }

    static func grantsMonthlyAccess(for state: Product.SubscriptionInfo.RenewalState) -> Bool {
        switch state {
        case .subscribed, .inGracePeriod:
            return true
        case .inBillingRetryPeriod, .expired, .revoked:
            return false
        default:
            return false
        }
    }

    static func applyingVerifiedPurchase(
        productID: String,
        revocationDate: Date?,
        expirationDate: Date?,
        now: Date = Date(),
        to current: RecordingEntitlement
    ) -> RecordingEntitlement {
        guard revocationDate == nil else { return current }
        var hasUnlock = current == .unlock || current == .both
        var hasMonthly = current == .monthly || current == .both
        if productID == unlockID {
            hasUnlock = true
        } else if productID == monthlyID {
            if let expirationDate, expirationDate <= now {
                return current
            }
            hasMonthly = true
        } else {
            return current
        }
        return RecordingEntitlement.resolve(hasUnlock: hasUnlock, hasMonthly: hasMonthly)
    }

    private static func isPastExpiration(_ transaction: Transaction) -> Bool {
        guard let expiration = transaction.expirationDate else { return false }
        return expiration <= Date()
    }

    func purchase(_ product: Product) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        statusMessage = nil
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    statusMessage = "The purchase could not be verified."
                    return false
                }
                await transaction.finish()
                await refreshEntitlements()
                let updated = Self.applyingVerifiedPurchase(
                    productID: transaction.productID,
                    revocationDate: transaction.revocationDate,
                    expirationDate: transaction.expirationDate,
                    to: entitlement
                )
                if updated != entitlement {
                    entitlement = updated
                    isUnlocked = entitlement != .none
                    entitlementReady = true
                }
                return isUnlocked
            case .userCancelled:
                return false
            case .pending:
                statusMessage = "The purchase is waiting for approval."
                return false
            @unknown default:
                statusMessage = "The purchase could not be completed."
                return false
            }
        } catch {
            statusMessage = error.localizedDescription
            return false
        }
    }

    func restore() async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        statusMessage = nil
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            if isUnlocked {
                return true
            }
            statusMessage = "No purchase was found."
            return false
        } catch {
            statusMessage = error.localizedDescription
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
