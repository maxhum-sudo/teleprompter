import StoreKit
import XCTest
@testable import Teleprompter

final class AnalyticsTests: XCTestCase {
    func testMissingKeyDisablesAnalytics() {
        let config = Analytics.Configuration.fromInfoDictionary([:])
        XCTAssertFalse(config.isEnabled)
        XCTAssertEqual(config.host, Analytics.defaultHost)
        XCTAssertTrue(config.apiKey.isEmpty)
    }

    func testBlankAndPlaceholderKeysDisableAnalytics() {
        let blanks = [
            ["POSTHOG_API_KEY": ""],
            ["POSTHOG_API_KEY": "   "],
            ["POSTHOG_API_KEY": "$(POSTHOG_API_KEY)"],
            ["POSTHOG_API_KEY": "phc_your_project_api_key"],
            ["POSTHOG_API_KEY": "REPLACE_ME"],
        ]
        for info in blanks {
            XCTAssertFalse(Analytics.Configuration.fromInfoDictionary(info).isEnabled, "\(info)")
        }
    }

    func testValidKeyEnablesAnalyticsAndKeepsDefaultHost() {
        let config = Analytics.Configuration.fromInfoDictionary([
            "POSTHOG_API_KEY": "phc_test_key",
        ])
        XCTAssertTrue(config.isEnabled)
        XCTAssertEqual(config.apiKey, "phc_test_key")
        XCTAssertEqual(config.host, "https://us.i.posthog.com")
    }

    func testCustomHostIsKeptAndEUIsEasyToSet() {
        let config = Analytics.Configuration.fromInfoDictionary([
            "POSTHOG_API_KEY": "phc_test_key",
            "POSTHOG_HOST": "https://eu.i.posthog.com",
        ])
        XCTAssertEqual(config.host, "https://eu.i.posthog.com")
    }

    func testUnresolvedHostFallsBackToUS() {
        let config = Analytics.Configuration.fromInfoDictionary([
            "POSTHOG_API_KEY": "phc_test_key",
            "POSTHOG_HOST": "$(POSTHOG_HOST)",
        ])
        XCTAssertEqual(config.host, Analytics.defaultHost)
    }

    func testEventNamesAreStable() {
        XCTAssertEqual(Analytics.Event.appOpened, "app_opened")
        XCTAssertEqual(Analytics.Event.onboardingCompleted, "onboarding_completed")
        XCTAssertEqual(Analytics.Event.scriptCreated, "script_created")
        XCTAssertEqual(Analytics.Event.aiScriptGenerated, "ai_script_generated")
        XCTAssertEqual(Analytics.Event.recordingStarted, "recording_started")
        XCTAssertEqual(Analytics.Event.recordingCompleted, "recording_completed")
        XCTAssertEqual(Analytics.Event.recordingExported, "recording_exported")
        XCTAssertEqual(Analytics.Event.recordingShared, "recording_shared")
        XCTAssertEqual(Analytics.Event.paywallViewed, "paywall_viewed")
        XCTAssertEqual(Analytics.Event.purchaseStarted, "purchase_started")
        XCTAssertEqual(Analytics.Event.purchaseCompleted, "purchase_completed")
        XCTAssertEqual(Analytics.Event.trialStarted, "trial_started")
        XCTAssertEqual(Analytics.Event.purchaseFailed, "purchase_failed")
        XCTAssertEqual(Analytics.Event.purchaseCancelled, "purchase_cancelled")
        XCTAssertEqual(Analytics.Event.restorePurchases, "restore_purchases")
    }

    func testSampleScriptIsNotACreatedScript() {
        var tracker = ScriptSourceTracker()
        tracker.noteChange(from: "", to: ScriptMetrics.sample, sample: ScriptMetrics.sample)
        XCTAssertEqual(tracker.source, .sample)
        tracker.noteChange(from: ScriptMetrics.sample, to: "   \n", sample: ScriptMetrics.sample)
        XCTAssertEqual(tracker.source, .sample)
    }

    func testSmallEditsAreTyped() {
        var tracker = ScriptSourceTracker()
        tracker.noteChange(from: ScriptMetrics.sample, to: "Look", sample: ScriptMetrics.sample)
        XCTAssertEqual(tracker.source, .typed)
        tracker.noteChange(from: "Look", to: "Look into", sample: ScriptMetrics.sample)
        XCTAssertEqual(tracker.source, .typed)
    }

    func testALargeInsertionIsPasted() {
        var tracker = ScriptSourceTracker()
        let pasted = String(repeating: "Hello from a pasted script. ", count: 8)
        XCTAssertGreaterThanOrEqual(pasted.count, ScriptSourceTracker.pasteInsertionThreshold)
        tracker.noteChange(from: ScriptMetrics.sample, to: pasted, sample: ScriptMetrics.sample)
        XCTAssertEqual(tracker.source, .pasted)
        tracker.noteChange(from: pasted, to: pasted + " extra", sample: ScriptMetrics.sample)
        XCTAssertEqual(tracker.source, .pasted, "Later typing should not erase a paste origin.")
    }

    func testReplacingTheSampleWithAShorterScriptIsStillPasted() {
        var tracker = ScriptSourceTracker()
        let pasted = String(repeating: "Short pasted line. ", count: 3)
        XCTAssertGreaterThanOrEqual(pasted.count, ScriptSourceTracker.pasteInsertionThreshold)
        XCTAssertLessThan(pasted.count, ScriptMetrics.sample.count)
        tracker.noteChange(from: ScriptMetrics.sample, to: pasted, sample: ScriptMetrics.sample)
        XCTAssertEqual(tracker.source, .pasted)
    }

    func testPersistedNonSampleScriptDefaultsToTyped() {
        var tracker = ScriptSourceTracker()
        tracker.loadPersisted("A script that was already on the phone", sample: ScriptMetrics.sample)
        XCTAssertEqual(tracker.source, .typed)
        tracker.loadPersisted(ScriptMetrics.sample, sample: ScriptMetrics.sample)
        XCTAssertEqual(tracker.source, .sample)
    }

    func testAIOriginSticksUntilTheScriptIsCleared() {
        var tracker = ScriptSourceTracker()
        tracker.markAI()
        XCTAssertEqual(tracker.source, .ai)
        tracker.noteChange(from: "generated", to: "generated and edited", sample: ScriptMetrics.sample)
        XCTAssertEqual(tracker.source, .ai)
        tracker.noteChange(from: "generated and edited", to: ScriptMetrics.sample, sample: ScriptMetrics.sample)
        XCTAssertEqual(tracker.source, .sample)
    }

    func testSubscriptionStatusNames() {
        XCTAssertEqual(Analytics.subscriptionStatusName(.none), "none")
        XCTAssertEqual(Analytics.subscriptionStatusName(.monthly), "monthly")
        XCTAssertEqual(Analytics.subscriptionStatusName(.unlock), "unlock")
        XCTAssertEqual(Analytics.subscriptionStatusName(.both), "both")
    }

    func testSubscriptionPeriodNames() {
        XCTAssertEqual(Analytics.periodName(unit: .month, value: 1), "month")
        XCTAssertEqual(Analytics.periodName(unit: .month, value: 3), "3_months")
        XCTAssertEqual(Analytics.periodName(unit: .year, value: 1), "year")
        XCTAssertEqual(Analytics.periodName(unit: .week, value: 1), "week")
        XCTAssertEqual(Analytics.periodName(unit: .day, value: 1), "day")
        XCTAssertEqual(Analytics.periodName(unit: nil, value: 1), "subscription")
    }

    func testMissingKeyStartDoesNotCrash() {
        Analytics.start(testing: true)
        Analytics.capture(Analytics.Event.appOpened)
        Analytics.setOptedOut(true)
        Analytics.setOptedOut(false)
        Analytics.setSubscriptionStatus(.none, originalTransactionID: nil)
        Analytics.scriptCreatedIfNeeded(script: "Hello", source: .typed)
    }
}
