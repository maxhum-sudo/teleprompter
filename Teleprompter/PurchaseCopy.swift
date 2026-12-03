enum PurchaseCopy {
    enum EditorNotice: Equatable {
        case none
        case beforeFreeRecording
        case freeRecordingUsed
    }

    static func editorNotice(entitlementReady: Bool, isUnlocked: Bool, hasUsedFreeRecording: Bool) -> EditorNotice {
        guard entitlementReady, !isUnlocked else { return .none }
        if hasUsedFreeRecording { return .freeRecordingUsed }
        return .beforeFreeRecording
    }

    static func shouldAcknowledgeTerms(entitlementReady: Bool, isUnlocked: Bool, hasAcknowledged: Bool) -> Bool {
        entitlementReady && !isUnlocked && !hasAcknowledged
    }

    static func acknowledgementCopy(hasUsedFreeRecording: Bool) -> String {
        hasUsedFreeRecording ? afterTheFreeRecording : beforeYouRecord
    }

    static let sameAccess = "Unlock and Teleprompter Monthly both unlock recording. Unlock is a one-time purchase. Teleprompter Monthly renews automatically every month until you cancel it."
    static let unlockDoesNotCancel = "Buying Unlock does not auto-cancel Teleprompter Monthly, and there is no refund. Cancel Teleprompter Monthly in your subscriptions."
    static let subscriptionTerms = "Payment is charged to the Apple Account when you confirm a purchase. Teleprompter Monthly renews each month unless you cancel at least a day before the period ends. The account is charged for renewal within 24 hours before the period ends. Manage or cancel the subscription in Settings."
    static let beforeYouRecord = "Play the script as many times as you want. Practice stays free. Your first finished recording is free to save. After that recording, the red Record button requires a purchase. The choices are Unlock, paid once, or Teleprompter Monthly, which renews until you cancel it."
    static let afterTheFreeRecording = "Your free recording has been used. Practice stays free. The red Record button now requires a purchase. The choices are Unlock, paid once, or Teleprompter Monthly, which renews until you cancel it."
    static let saveTheFreeRecording = "Save to Photos now, or use Share. If you close without saving, it is discarded. Record again returns to the prompter and does not charge you. On the prompter, the red Record button then requires a purchase. The choices are Unlock, paid once, or Teleprompter Monthly, which renews until you cancel it. Practice stays free."

    static let payOnceName = "Pay once"
    static let payMonthlyName = "Pay monthly"
    static let payOnceCadence = "One-time purchase"
    static let payMonthlyCadence = "Renews each month"
    static let payOncePoints = [
        "Own current features forever",
        "Updates included",
    ]
    static let payMonthlyPoints = [
        "Lowest price for a month",
        "Updates included",
    ]

    /// StoreKit's `displayPrice` is already formatted for the Apple Account storefront.
    /// This only attaches the billing period. It never invents a currency.
    static func cardPrice(displayPrice: String?, perMonth: Bool) -> String? {
        guard let displayPrice, !displayPrice.isEmpty else { return nil }
        return perMonth ? "\(displayPrice) / month" : displayPrice
    }

    static func unlockTitle(price: String?) -> String {
        guard let price else { return "Unlock, one-time purchase" }
        return "Unlock for \(price), one-time purchase"
    }

    static func monthlyTitle(price: String?) -> String {
        guard let price else { return "Teleprompter Monthly, renews automatically" }
        return "Teleprompter Monthly · \(price) a month, renews automatically"
    }
}
