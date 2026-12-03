import Foundation
import PostHog
import StoreKit
import SwiftUI

enum Analytics {
    static let apiKeyPlistKey = "POSTHOG_API_KEY"
    static let hostPlistKey = "POSTHOG_HOST"
    static let defaultHost = "https://us.i.posthog.com"
    static let optOutStorageKey = "analyticsOptedOut"

    enum Event {
        static let appOpened = "app_opened"
        static let onboardingCompleted = "onboarding_completed"
        static let scriptCreated = "script_created"
        static let aiScriptGenerated = "ai_script_generated"
        static let recordingStarted = "recording_started"
        static let recordingCompleted = "recording_completed"
        static let recordingExported = "recording_exported"
        static let recordingShared = "recording_shared"
        static let paywallViewed = "paywall_viewed"
        static let purchaseStarted = "purchase_started"
        static let purchaseCompleted = "purchase_completed"
        static let trialStarted = "trial_started"
        static let purchaseFailed = "purchase_failed"
        static let purchaseCancelled = "purchase_cancelled"
        static let restorePurchases = "restore_purchases"
    }

    struct Configuration: Equatable {
        let apiKey: String
        let host: String

        var isEnabled: Bool { !apiKey.isEmpty }

        static func fromBundle(_ bundle: Bundle = .main) -> Configuration {
            fromInfoDictionary(bundle.infoDictionary)
        }

        static func fromInfoDictionary(_ info: [String: Any]?) -> Configuration {
            Configuration(
                apiKey: sanitizedKey(info?[Analytics.apiKeyPlistKey] as? String),
                host: sanitizedHost(info?[Analytics.hostPlistKey] as? String)
            )
        }

        private static func sanitizedKey(_ value: String?) -> String {
            let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return "" }
            if trimmed.hasPrefix("$(") { return "" }
            if trimmed == "phc_your_project_api_key" || trimmed == "REPLACE_ME" { return "" }
            return trimmed
        }

        private static func sanitizedHost(_ value: String?) -> String {
            let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("$(") {
                return Analytics.defaultHost
            }
            return trimmed
        }
    }

    private static var enabled = false
    private static var lastPersonSignature: String?
    private static let lastScriptFingerprintKey = "analytics.lastScriptFingerprint"

    static func start(testing: Bool, bundle: Bundle = .main) {
        guard !testing else { return }
        let configuration = Configuration.fromBundle(bundle)
        guard configuration.isEnabled else { return }

        let config = PostHogConfig(projectToken: configuration.apiKey, host: configuration.host)
        config.sessionReplay = false
        config.captureScreenViews = false
        config.captureApplicationLifecycleEvents = false
        config.captureElementInteractions = false
        config.surveys = false
        config.personProfiles = .identifiedOnly
        config.optOut = UserDefaults.standard.bool(forKey: optOutStorageKey)
        PostHogSDK.shared.setup(config)
        enabled = true
        capture(Event.appOpened)
    }

    static var isOptedOut: Bool {
        UserDefaults.standard.bool(forKey: optOutStorageKey)
    }

    static func setOptedOut(_ optedOut: Bool) {
        UserDefaults.standard.set(optedOut, forKey: optOutStorageKey)
        guard enabled else { return }
        if optedOut {
            PostHogSDK.shared.optOut()
        } else {
            PostHogSDK.shared.optIn()
        }
    }

    static func capture(_ event: String, properties: [String: Any] = [:]) {
        guard enabled else { return }
        PostHogSDK.shared.capture(event, properties: properties)
    }

    static func scriptCreatedIfNeeded(script: String, source: ScriptSource) {
        guard enabled else { return }
        guard source != .sample else { return }
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let fingerprint = scriptFingerprint(source: source, text: trimmed)
        if UserDefaults.standard.string(forKey: lastScriptFingerprintKey) == fingerprint {
            return
        }
        UserDefaults.standard.set(fingerprint, forKey: lastScriptFingerprintKey)
        capture(Event.scriptCreated, properties: [
            "source": source.rawValue,
            "character_count": trimmed.count,
        ])
    }

    static func aiScriptGenerated(characterCount: Int) {
        capture(Event.aiScriptGenerated, properties: [
            "character_count": characterCount,
        ])
    }

    static func onboardingCompleted() {
        capture(Event.onboardingCompleted)
    }

    static func recordingStarted(isFreeRecording: Bool) {
        capture(Event.recordingStarted, properties: [
            "is_free_recording": isFreeRecording,
        ])
    }

    static func recordingCompleted(duration: TimeInterval, isFreeRecording: Bool) {
        capture(Event.recordingCompleted, properties: [
            "duration_seconds": max(0, Int(duration.rounded())),
            "is_free_recording": isFreeRecording,
        ])
    }

    static func recordingExported(destination: String) {
        capture(Event.recordingExported, properties: [
            "destination": destination,
        ])
    }

    static func recordingShared() {
        capture(Event.recordingShared)
    }

    static func paywallViewed(placement: String, trigger: String) {
        capture(Event.paywallViewed, properties: [
            "placement": placement,
            "trigger": trigger,
        ])
    }

    static func purchaseStarted(productID: String, period: String) {
        capture(Event.purchaseStarted, properties: [
            "product_id": productID,
            "period": period,
        ])
    }

    static func purchaseCompleted(productID: String, period: String) {
        capture(Event.purchaseCompleted, properties: [
            "product_id": productID,
            "period": period,
        ])
    }

    static func trialStarted(productID: String, period: String) {
        capture(Event.trialStarted, properties: [
            "product_id": productID,
            "period": period,
        ])
    }

    static func purchaseFailed(productID: String, reason: String) {
        capture(Event.purchaseFailed, properties: [
            "product_id": productID,
            "reason": reason,
        ])
    }

    static func purchaseCancelled(productID: String) {
        capture(Event.purchaseCancelled, properties: [
            "product_id": productID,
        ])
    }

    static func restorePurchases(foundPurchase: Bool) {
        capture(Event.restorePurchases, properties: [
            "found_purchase": foundPurchase,
        ])
    }

    static func setSubscriptionStatus(_ entitlement: RecordingEntitlement, originalTransactionID: UInt64?) {
        guard enabled else { return }
        let status = subscriptionStatusName(entitlement)
        let signature = "\(status)|\(originalTransactionID.map(String.init) ?? "")"
        guard signature != lastPersonSignature else { return }
        lastPersonSignature = signature

        let properties: [String: Any] = [
            "subscription_status": status,
            "is_unlocked": entitlement != .none,
        ]
        PostHogSDK.shared.register(properties)
        if let originalTransactionID {
            PostHogSDK.shared.identify(
                "app_store_\(originalTransactionID)",
                userProperties: properties
            )
        }
    }

    static func subscriptionStatusName(_ entitlement: RecordingEntitlement) -> String {
        switch entitlement {
        case .none: return "none"
        case .monthly: return "monthly"
        case .unlock: return "unlock"
        case .both: return "both"
        }
    }

    static func period(for product: Product) -> String {
        switch product.type {
        case .nonConsumable:
            return "lifetime"
        case .autoRenewable:
            return periodName(
                unit: product.subscription?.subscriptionPeriod.unit,
                value: product.subscription?.subscriptionPeriod.value ?? 1
            )
        default:
            return String(describing: product.type)
        }
    }

    static func periodName(unit: Product.SubscriptionPeriod.Unit?, value: Int) -> String {
        guard let unit else { return "subscription" }
        let suffix: String
        switch unit {
        case .day: suffix = "day"
        case .week: suffix = "week"
        case .month: suffix = "month"
        case .year: suffix = "year"
        @unknown default: return "subscription"
        }
        return value == 1 ? suffix : "\(value)_\(suffix)s"
    }

    private static func scriptFingerprint(source: ScriptSource, text: String) -> String {
        var hash: UInt64 = 5381
        for byte in text.utf8 {
            hash = hash &* 33 &+ UInt64(byte)
        }
        return "\(source.rawValue):\(text.count):\(hash)"
    }

    static func isIntroductoryTrial(product: Product, transaction: Transaction) -> Bool {
        guard product.subscription?.introductoryOffer?.paymentMode == .freeTrial else {
            return false
        }
        if #available(iOS 17.2, *) {
            return transaction.offerType == .introductory
        }
        return true
    }
}

enum ScriptSource: String, Equatable {
    case typed
    case pasted
    case ai
    case sample
}

struct ScriptSourceTracker: Equatable {
    static let pasteInsertionThreshold = 40

    private(set) var source: ScriptSource = .sample

    mutating func noteChange(from old: String, to new: String, sample: String) {
        let trimmed = new.trimmingCharacters(in: .whitespacesAndNewlines)
        let sampleTrimmed = sample.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == sampleTrimmed {
            source = .sample
            return
        }
        let inserted = max(0, new.count - old.count)
        let deleted = max(0, old.count - new.count)
        let replacedSample = old.trimmingCharacters(in: .whitespacesAndNewlines) == sampleTrimmed
        let looksLikePaste = inserted >= Self.pasteInsertionThreshold
            || (replacedSample && trimmed.count >= Self.pasteInsertionThreshold)
            || (deleted >= Self.pasteInsertionThreshold && trimmed.count >= Self.pasteInsertionThreshold)
        if looksLikePaste {
            source = .pasted
        } else if source == .sample || source == .typed {
            source = .typed
        }
    }

    mutating func markAI() {
        source = .ai
    }

    mutating func loadPersisted(_ script: String, sample: String) {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        let sampleTrimmed = sample.trimmingCharacters(in: .whitespacesAndNewlines)
        source = trimmed.isEmpty || trimmed == sampleTrimmed ? .sample : .typed
    }
}

struct AnalyticsPrivacyToggle: View {
    @AppStorage(Analytics.optOutStorageKey) private var optedOut = false

    var body: some View {
        Toggle("Share analytics", isOn: Binding(
            get: { !optedOut },
            set: { enabled in
                optedOut = !enabled
                Analytics.setOptedOut(!enabled)
            }
        ))
        .font(.footnote)
        .tint(.white)
    }
}
