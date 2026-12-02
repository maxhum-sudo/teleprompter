# Paywall review fixes — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the paywall and the monthly-to-unlock path clear enough for App Review, tell people before they spend the free recording, and do not pretend StoreKit can convert a subscription into a non-consumable.

**Architecture:** `PurchaseCopy` holds the strings the editor, the free-recording playback, the paywall, the plan sheet, and the tests share. `PurchaseStore` records whether the current entitlement is none, monthly, unlock, or both. The editor and the free recording's playback explain practice and the two purchases before anyone is asked to pay. `PaywallView` stays the purchase sheet for a locked recorder. `PlanView` is the sheet a person who already purchased opens from the editor or the prompter. Buying Unlock never cancels Teleprompter Monthly. The plan sheet stays open and offers Apple's manage-subscriptions sheet.

**Tech Stack:** SwiftUI, StoreKit 2, iOS 17, XCTest, `xcodebuild`.

## Global Constraints

- Download price stays Free. Practice never shows the paywall.
- The free recording is consumed only when `CameraRecorder.finishedURL` is set.
- Product ids stay `com.teleprompter.mvp.unlock` and `com.teleprompter.mvp.monthly`.
- Prices shown on a control come only from `Product.displayPrice`. No "$4.99" or "$0.99" fallback.
- A successful purchase on the paywall closes that sheet and does not start recording.
- Buying Unlock does not auto-cancel Teleprompter Monthly, and there is no refund. The copy tells the person to cancel Teleprompter Monthly in their subscriptions.
- Do not call `AppStore.sync()` anywhere except `PurchaseStore.restore`.
- Do not use the words "free trial".
- Before the free recording is spent, the editor says practice can be repeated as many times as they want, the first finished recording is free to save, and the red Record button requires a purchase only after that recording.
- After that free recording is spent, and only while recording is still locked, the editor says the free recording has been used and the red Record button now requires a purchase. It does not say the first recording is still free to save.
- On playback of that free recording, say to save it to Photos or share it now. Say Record again returns to the prompter and does not charge. Say the red Record button on the prompter then requires a purchase.
- Do not use the phrase "the next time you tap Record" on the editor or on playback.
- That advance notice names both choices: Unlock, paid once, and Teleprompter Monthly, which renews until cancelled. It must not say a subscription is the only way to record again.
- The advance notice shows no dollar amount. Prices appear only on the paywall, from `Product.displayPrice`.
- The notice uses "Save to Photos" and "Share". Do not add a Download button or call Save a download.
- "Record again" on playback only returns to the prompter. The notice must not say that button charges them.
- Show the advance notice only when the entitlement check has finished and the person is still locked. Hide it once they are unlocked.
- Unverified, revoked, and expired transactions do not unlock.
- Privacy policy URL: `https://maxhum-sudo.github.io/teleprompter/privacy.html`
- Terms URL: `https://www.apple.com/legal/internet-services/itunes/dev/stdeula/`
- Do not commit unless the user asks.
- Do not edit screenshot or header artwork. The US prices on those images still match the products.

## File structure

- Create: `Teleprompter/PurchaseCopy.swift` — shared titles, the advance notice, and the subscription disclosure
- Create: `Teleprompter/PlanView.swift` — sheet for someone who already purchased
- Modify: `Teleprompter/PurchaseStore.swift` — publish `RecordingEntitlement`
- Modify: `Teleprompter/PaywallView.swift` — disclosure, no fallback price, Close
- Modify: `Teleprompter/ContentView.swift` — advance notice, Plan entry, and record progress
- Modify: `Teleprompter.xcodeproj/project.pbxproj` — compile the two new Swift files
- Modify: `TeleprompterTests/FeatureTests.swift` — copy and entitlement-rule tests
- Modify: `TeleprompterTests/PurchaseTests.swift` — StoreKit entitlement tests
- Modify: `AppStore/listing.txt`, `site/help.html`, `site/privacy.html`
- Modify: `docs/superpowers/specs/2026-11-30-paywall-design.md` — replace the two sentences this plan supersedes

---

### Task 1: Shared purchase copy

**Files:**
- Create: `Teleprompter/PurchaseCopy.swift`
- Modify: `Teleprompter.xcodeproj/project.pbxproj`
- Test: `TeleprompterTests/FeatureTests.swift`

**Interfaces:**
- Consumes: nothing
- Produces:
  - `enum PurchaseCopy`
  - `PurchaseCopy.unlockTitle(price: String?) -> String`
  - `PurchaseCopy.monthlyTitle(price: String?) -> String`
  - `PurchaseCopy.sameAccess: String`
  - `PurchaseCopy.unlockDoesNotCancel: String`
  - `PurchaseCopy.subscriptionTerms: String`
  - `PurchaseCopy.EditorNotice` with cases `none`, `beforeFreeRecording`, `freeRecordingUsed`
  - `PurchaseCopy.editorNotice(entitlementReady:isUnlocked:hasUsedFreeRecording:) -> EditorNotice`
  - `PurchaseCopy.beforeYouRecord: String`
  - `PurchaseCopy.afterTheFreeRecording: String`
  - `PurchaseCopy.saveTheFreeRecording: String`

- [ ] **Step 1: Write the failing test**

Add this test to `TeleprompterTests/FeatureTests.swift`:

```swift
func testPurchaseCopyKeepsPricesOutUntilStoreKitSendsThem() {
    XCTAssertEqual(PurchaseCopy.unlockTitle(price: nil), "Unlock")
    XCTAssertEqual(PurchaseCopy.unlockTitle(price: "$4.99"), "Unlock for $4.99")
    XCTAssertEqual(PurchaseCopy.monthlyTitle(price: nil), "Teleprompter Monthly")
    XCTAssertEqual(PurchaseCopy.monthlyTitle(price: "$0.99"), "Teleprompter Monthly · $0.99 a month")
    XCTAssertFalse(PurchaseCopy.unlockTitle(price: nil).contains("$"))
    XCTAssertFalse(PurchaseCopy.monthlyTitle(price: nil).contains("$"))
    XCTAssertTrue(PurchaseCopy.subscriptionTerms.contains("within 24 hours"))
    XCTAssertTrue(PurchaseCopy.subscriptionTerms.contains("Apple Account"))
    XCTAssertTrue(PurchaseCopy.sameAccess.contains("both unlock recording"))
    XCTAssertTrue(PurchaseCopy.unlockDoesNotCancel.contains("does not auto-cancel"))
    XCTAssertTrue(PurchaseCopy.unlockDoesNotCancel.contains("no refund"))
    XCTAssertTrue(PurchaseCopy.unlockDoesNotCancel.contains("your subscriptions"))
    XCTAssertTrue(PurchaseCopy.beforeYouRecord.contains("as many times as you want"))
    XCTAssertTrue(PurchaseCopy.beforeYouRecord.contains("first finished recording is free to save"))
    XCTAssertTrue(PurchaseCopy.beforeYouRecord.contains("After that recording"))
    XCTAssertFalse(PurchaseCopy.beforeYouRecord.contains("next time you tap Record"))
    XCTAssertTrue(PurchaseCopy.beforeYouRecord.contains("Unlock"))
    XCTAssertTrue(PurchaseCopy.beforeYouRecord.contains("Teleprompter Monthly"))
    XCTAssertTrue(PurchaseCopy.afterTheFreeRecording.contains("free recording has been used"))
    XCTAssertTrue(PurchaseCopy.afterTheFreeRecording.contains("red Record button"))
    XCTAssertFalse(PurchaseCopy.afterTheFreeRecording.contains("free to save"))
    XCTAssertTrue(PurchaseCopy.afterTheFreeRecording.contains("Unlock"))
    XCTAssertTrue(PurchaseCopy.afterTheFreeRecording.contains("Teleprompter Monthly"))
    XCTAssertTrue(PurchaseCopy.saveTheFreeRecording.contains("Save to Photos"))
    XCTAssertTrue(PurchaseCopy.saveTheFreeRecording.contains("Share"))
    XCTAssertTrue(PurchaseCopy.saveTheFreeRecording.contains("Record again returns to the prompter"))
    XCTAssertTrue(PurchaseCopy.saveTheFreeRecording.contains("red Record button"))
    XCTAssertFalse(PurchaseCopy.saveTheFreeRecording.contains("next time you tap Record"))
    XCTAssertTrue(PurchaseCopy.saveTheFreeRecording.contains("Unlock"))
    XCTAssertTrue(PurchaseCopy.saveTheFreeRecording.contains("Teleprompter Monthly"))
    XCTAssertEqual(PurchaseCopy.editorNotice(entitlementReady: false, isUnlocked: false, hasUsedFreeRecording: false), .none)
    XCTAssertEqual(PurchaseCopy.editorNotice(entitlementReady: true, isUnlocked: true, hasUsedFreeRecording: false), .none)
    XCTAssertEqual(PurchaseCopy.editorNotice(entitlementReady: true, isUnlocked: true, hasUsedFreeRecording: true), .none)
    XCTAssertEqual(PurchaseCopy.editorNotice(entitlementReady: true, isUnlocked: false, hasUsedFreeRecording: false), .beforeFreeRecording)
    XCTAssertEqual(PurchaseCopy.editorNotice(entitlementReady: true, isUnlocked: false, hasUsedFreeRecording: true), .freeRecordingUsed)
    let combined = [
        PurchaseCopy.sameAccess,
        PurchaseCopy.unlockDoesNotCancel,
        PurchaseCopy.subscriptionTerms,
        PurchaseCopy.beforeYouRecord,
        PurchaseCopy.afterTheFreeRecording,
        PurchaseCopy.saveTheFreeRecording,
    ].joined(separator: " ")
    XCTAssertFalse(combined.lowercased().contains("free trial"))
    XCTAssertFalse(combined.lowercased().contains("only way"))
    XCTAssertFalse(PurchaseCopy.subscriptionTerms.contains("$"))
    XCTAssertFalse(PurchaseCopy.beforeYouRecord.contains("$"))
    XCTAssertFalse(PurchaseCopy.afterTheFreeRecording.contains("$"))
    XCTAssertFalse(PurchaseCopy.saveTheFreeRecording.contains("$"))
}
```

- [ ] **Step 2: Run the test and confirm it fails to compile**

Run:

```bash
xcodebuild -project Teleprompter.xcodeproj -scheme Teleprompter -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:TeleprompterTests/FeatureTests/testPurchaseCopyKeepsPricesOutUntilStoreKitSendsThem test
```

If that destination does not exist, run `xcrun simctl list devices available`, pick an available iPhone, and substitute its name. Expected: the test target fails because `PurchaseCopy` does not exist.

- [ ] **Step 3: Add the type and the Xcode file references**

Create `Teleprompter/PurchaseCopy.swift`:

```swift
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

    static let sameAccess = "Unlock and Teleprompter Monthly both unlock recording. Unlock is a single payment. Teleprompter Monthly renews every month until you cancel it."
    static let unlockDoesNotCancel = "Buying Unlock does not auto-cancel Teleprompter Monthly, and there is no refund. Cancel Teleprompter Monthly in your subscriptions."
    static let subscriptionTerms = "Payment is charged to the Apple Account when you confirm a purchase. Teleprompter Monthly renews each month unless you cancel at least a day before the period ends. The account is charged for renewal within 24 hours before the period ends. Manage or cancel the subscription in Settings."
    static let beforeYouRecord = "Play the script as many times as you want. Practice stays free. Your first finished recording is free to save. After that recording, the red Record button requires a purchase. The choices are Unlock, paid once, or Teleprompter Monthly, which renews until you cancel it."
    static let afterTheFreeRecording = "Your free recording has been used. Practice stays free. The red Record button now requires a purchase. The choices are Unlock, paid once, or Teleprompter Monthly, which renews until you cancel it."
    static let saveTheFreeRecording = "Save to Photos now, or use Share. If you close without saving, it is discarded. Record again returns to the prompter and does not charge you. On the prompter, the red Record button then requires a purchase. The choices are Unlock, paid once, or Teleprompter Monthly, which renews until you cancel it. Practice stays free."

    static func unlockTitle(price: String?) -> String {
        guard let price else { return "Unlock" }
        return "Unlock for \(price)"
    }

    static func monthlyTitle(price: String?) -> String {
        guard let price else { return "Teleprompter Monthly" }
        return "Teleprompter Monthly · \(price) a month"
    }
}
```

In `project.pbxproj`, add the build file beside the other `PBXBuildFile` entries:

```
A10000000000000000000021 /* PurchaseCopy.swift in Sources */ = {isa = PBXBuildFile; fileRef = A20000000000000000000013 /* PurchaseCopy.swift */; };
```

Add the file reference beside the other Swift file references:

```
A20000000000000000000013 /* PurchaseCopy.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = PurchaseCopy.swift; sourceTree = "<group>"; };
```

Add `A20000000000000000000013 /* PurchaseCopy.swift */,` to the `Teleprompter` group's children, after `PaywallView.swift`.

Add `A10000000000000000000021 /* PurchaseCopy.swift in Sources */,` to the app target's `PBXSourcesBuildPhase` files, after `PaywallView.swift in Sources`.

- [ ] **Step 4: Run the same test command**

Expected: `testPurchaseCopyKeepsPricesOutUntilStoreKitSendsThem` passes.

---

### Task 2: Tell monthly, unlock, and both apart

**Files:**
- Modify: `Teleprompter/PurchaseStore.swift`
- Test: `TeleprompterTests/FeatureTests.swift`
- Test: `TeleprompterTests/PurchaseTests.swift`

**Interfaces:**
- Consumes: nothing from Task 1
- Produces:
  - `enum RecordingEntitlement: Equatable` with cases `none`, `monthly`, `unlock`, `both`
  - `RecordingEntitlement.resolve(hasUnlock: Bool, hasMonthly: Bool) -> RecordingEntitlement`
  - `PurchaseStore.entitlement: RecordingEntitlement` (`@Published private(set)`)
  - `isUnlocked` stays `entitlement != .none`

- [ ] **Step 1: Write the failing rule test**

Add to `FeatureTests.swift`:

```swift
func testEntitlementRule() {
    XCTAssertEqual(RecordingEntitlement.resolve(hasUnlock: false, hasMonthly: false), .none)
    XCTAssertEqual(RecordingEntitlement.resolve(hasUnlock: false, hasMonthly: true), .monthly)
    XCTAssertEqual(RecordingEntitlement.resolve(hasUnlock: true, hasMonthly: false), .unlock)
    XCTAssertEqual(RecordingEntitlement.resolve(hasUnlock: true, hasMonthly: true), .both)
}
```

- [ ] **Step 2: Run that test and confirm it fails to compile**

Use the same `xcodebuild` destination as Task 1, with `-only-testing:TeleprompterTests/FeatureTests/testEntitlementRule`. Expected: `RecordingEntitlement` does not exist.

- [ ] **Step 3: Add the enum and publish it from the store**

Add this enum at the top of `Teleprompter/PurchaseStore.swift`, above `PurchaseStore`:

```swift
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
```

Add this property beside `isUnlocked`:

```swift
@Published private(set) var entitlement: RecordingEntitlement = .none
```

Replace the body of `refreshEntitlements()` with:

```swift
func refreshEntitlements() async {
    var hasUnlock = false
    var hasMonthly = false
    for await result in Transaction.currentEntitlements {
        guard case .verified(let transaction) = result else { continue }
        guard transaction.revocationDate == nil else { continue }
        if let expiration = transaction.expirationDate, expiration <= Date() {
            continue
        }
        if transaction.productID == Self.unlockID {
            hasUnlock = true
        }
        if transaction.productID == Self.monthlyID {
            hasMonthly = true
        }
    }
    entitlement = RecordingEntitlement.resolve(hasUnlock: hasUnlock, hasMonthly: hasMonthly)
    isUnlocked = entitlement != .none
    entitlementReady = true
}
```

Leave `purchase`, `restore`, and `listenForUpdates` calling `refreshEntitlements()`. Do not add `AppStore.sync()` anywhere else.

- [ ] **Step 4: Extend the StoreKit tests**

In `testBuyingTheUnlockAllowsRecording`, after `XCTAssertTrue(store.isUnlocked)`, add:

```swift
XCTAssertEqual(store.entitlement, .unlock)
```

In `testAnExpiredMonthLocksRecordingAgain`, after `XCTAssertFalse(store.isUnlocked)`, add:

```swift
XCTAssertEqual(store.entitlement, .none)
```

In `testTheOneTimeUnlockSurvivesAnExpiredMonth`, after the final `XCTAssertTrue(store.isUnlocked)`, add:

```swift
XCTAssertEqual(store.entitlement, .unlock)
```

Add these two tests to `PurchaseTests`:

```swift
func testACurrentMonthIsTheMonthlyEntitlement() async throws {
    let store = try await makeReadyStore()
    _ = try await session.buyProduct(identifier: PurchaseStore.monthlyID)
    await store.refreshEntitlements()
    XCTAssertEqual(store.entitlement, .monthly)
    XCTAssertTrue(store.isUnlocked)
}

func testBuyingUnlockDuringACurrentMonthKeepsBoth() async throws {
    let store = try await makeReadyStore()
    _ = try await session.buyProduct(identifier: PurchaseStore.monthlyID)
    await store.refreshEntitlements()
    let bought = await store.purchase(try XCTUnwrap(store.unlockProduct))
    XCTAssertTrue(bought)
    XCTAssertEqual(store.entitlement, .both)
    XCTAssertTrue(store.isUnlocked)
}
```

- [ ] **Step 5: Run the entitlement tests**

```bash
xcodebuild -project Teleprompter.xcodeproj -scheme Teleprompter -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:TeleprompterTests/FeatureTests/testEntitlementRule -only-testing:TeleprompterTests/PurchaseTests test
```

Expected: the rule test and the purchase tests pass. Substitute an available iPhone name if `iPhone 16` is missing.

---

### Task 3: Paywall disclosure

**Files:**
- Modify: `Teleprompter/PaywallView.swift`
- Consumes: `PurchaseCopy` from Task 1

**Interfaces:**
- Consumes: `PurchaseCopy.unlockTitle`, `monthlyTitle`, `sameAccess`, `unlockDoesNotCancel`, `subscriptionTerms`
- Produces: the paywall sheet a locked Record tap already presents. `onUnlocked` still runs only after `purchase` or `restore` returns true. Leave the title "Keep recording" and the sentence "Your first recording is free. Unlock recording to keep going." in place above `PurchaseCopy.sameAccess`, so the purchase screen still says the first recording was free and then names both choices.

- [ ] **Step 1: Replace the button titles, the legal line, and add Close**

In `PaywallView`, add `@Environment(\.dismiss) private var dismiss`.

Keep the existing title and the sentence "Your first recording is free. Unlock recording to keep going." Place `PurchaseCopy.sameAccess` directly under that sentence, then `PurchaseCopy.unlockDoesNotCancel`. Replace the two `purchaseButton` calls and the legal `Text` so the body contains this block in this order. Keep the status message, Try again, Restore, and the privacy and terms links where they are.

```swift
Text(PurchaseCopy.sameAccess)
    .font(.subheadline)
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)

Text(PurchaseCopy.unlockDoesNotCancel)
    .font(.subheadline)
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)

purchaseButton(
    title: PurchaseCopy.unlockTitle(price: store.unlockProduct?.displayPrice),
    filled: true,
    enabled: store.unlockProduct != nil
) {
    buy(store.unlockProduct)
}

purchaseButton(
    title: PurchaseCopy.monthlyTitle(price: store.monthlyProduct?.displayPrice),
    filled: false,
    enabled: store.monthlyProduct != nil
) {
    buy(store.monthlyProduct)
}
```

Replace the subscription footnote with:

```swift
Text(PurchaseCopy.subscriptionTerms)
    .font(.footnote)
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)
```

At the top of the `VStack`, before the title, add:

```swift
HStack {
    Spacer()
    Button("Close") { dismiss() }
        .font(.headline)
}
```

On the sheet's outer stack, add `.presentationDragIndicator(.visible)`. Do not set `interactiveDismissDisabled`.

Delete the old title expressions that interpolate `"Unlock for $4.99"` and `"$0.99 a month"`. A search of `PaywallView.swift` for `$4.99` and `$0.99` must find nothing.

- [ ] **Step 2: Build**

```bash
xcodebuild -project Teleprompter.xcodeproj -scheme Teleprompter -destination 'generic/platform=iOS Simulator' -quiet build
```

Expected: the build succeeds.

---

### Task 4: Tell them before the free recording is spent

**Files:**
- Modify: `Teleprompter/ContentView.swift`
- Consumes: `PurchaseCopy.editorNotice`, `beforeYouRecord`, `afterTheFreeRecording`, and `saveTheFreeRecording` from Task 1

**Interfaces:**
- Consumes: `PurchaseStore.entitlementReady`, `PurchaseStore.isUnlocked`, and the existing `hasUsedFreeRecording` flag
- Produces: the editor note and the playback note. Task 5 adds Plan on top of this and must not remove either note.

The app keeps a recording only through Save to Photos or Share. There is no download action. "Record again" on playback returns to the prompter and does not purchase anything. The red Record button on the prompter is the one that opens the paywall. The editor uses `editorNotice` so the "free to save" sentence disappears once `hasUsedFreeRecording` is true. Playback always uses `saveTheFreeRecording` while locked, because that screen is the free recording itself. `hasUsedFreeRecording` is already set when playback appears, so do not use `editorNotice` to choose the playback text.

- [ ] **Step 1: Add the store and the free-recording flag to the editor**

In `ContentView`, add:

```swift
@EnvironmentObject private var purchases: PurchaseStore
@AppStorage("hasUsedFreeRecording") private var hasUsedFreeRecording = false
```

`StageView` already stores the same key. Do not rename it.

Under the existing subtitle, choose the note with `editorNotice`:

```swift
switch PurchaseCopy.editorNotice(
    entitlementReady: purchases.entitlementReady,
    isUnlocked: purchases.isUnlocked,
    hasUsedFreeRecording: hasUsedFreeRecording
) {
case .none:
    EmptyView()
case .beforeFreeRecording:
    Text(PurchaseCopy.beforeYouRecord)
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
case .freeRecordingUsed:
    Text(PurchaseCopy.afterTheFreeRecording)
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
}
```

- [ ] **Step 2: Show the save warning on the free recording's playback**

Add `notice: String?` to `ReviewView` and, when it is non-nil, show it above the Save to Photos button:

```swift
if let notice {
    Text(notice)
        .font(.subheadline)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20)
}
```

In `StageView.review`, pass the notice only while locked:

```swift
ReviewView(
    url: url,
    notice: purchases.entitlementReady && !purchases.isUnlocked ? PurchaseCopy.saveTheFreeRecording : nil
) {
```

Keep the existing `onRecordAgain` and `onClose` closures. Do not change what those buttons do.

- [ ] **Step 3: Build**

```bash
xcodebuild -project Teleprompter.xcodeproj -scheme Teleprompter -destination 'generic/platform=iOS Simulator' -quiet build
```

Expected: the build succeeds.

---

### Task 5: Plan sheet and record progress

**Files:**
- Create: `Teleprompter/PlanView.swift`
- Modify: `Teleprompter.xcodeproj/project.pbxproj`
- Modify: `Teleprompter/ContentView.swift`
- Consumes: `PurchaseStore.entitlement`, `PurchaseCopy`

**Interfaces:**
- Consumes: `RecordingEntitlement`, `PurchaseStore.purchase`, `PurchaseStore.restore`, `PurchaseStore.refreshEntitlements`, `PurchaseCopy.sameAccess`, `PurchaseCopy.unlockDoesNotCancel`, `PurchaseCopy.subscriptionTerms`, `PurchaseCopy.unlockTitle`
- Produces: `PlanView(store: PurchaseStore)`. The sheet stays open after a successful Unlock purchase.

- [ ] **Step 1: Write `PlanView.swift`**

```swift
import StoreKit
import SwiftUI

struct PlanView: View {
    @ObservedObject var store: PurchaseStore
    @Environment(\.dismiss) private var dismiss

    private let privacyURL = URL(string: "https://maxhum-sudo.github.io/teleprompter/privacy.html")!
    private let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .font(.headline)
            }

            switch store.entitlement {
            case .monthly:
                Text("Teleprompter Monthly")
                    .font(.largeTitle.bold())
                Text("You can record. This plan renews every month until you cancel it.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(PurchaseCopy.unlockDoesNotCancel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                unlockButton
                manageButton
            case .unlock:
                Text("Unlocked")
                    .font(.largeTitle.bold())
                Text("Recording stays unlocked with your one-time purchase.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .both:
                Text("Unlocked")
                    .font(.largeTitle.bold())
                Text("Recording stays unlocked with your one-time purchase. Teleprompter Monthly stays active until this paid month ends.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(PurchaseCopy.unlockDoesNotCancel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                manageButton
            case .none:
                Text("No purchase yet")
                    .font(.largeTitle.bold())
                Text("After the free recording, Record offers Unlock and Teleprompter Monthly.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let statusMessage = store.statusMessage {
                Text(statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button("Restore Purchases") {
                Task { _ = await store.restore() }
            }
            .font(.headline)

            Text(PurchaseCopy.subscriptionTerms)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 16) {
                Link("Privacy Policy", destination: privacyURL)
                Link("Terms of Use", destination: termsURL)
            }
            .font(.footnote)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black)
        .foregroundStyle(.white)
        .presentationBackground(Color.black)
        .presentationDragIndicator(.visible)
    }

    private var unlockButton: some View {
        Button {
            guard let product = store.unlockProduct else { return }
            Task { _ = await store.purchase(product) }
        } label: {
            Text(PurchaseCopy.unlockTitle(price: store.unlockProduct?.displayPrice))
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(store.unlockProduct == nil ? Color.white.opacity(0.28) : Color.white, in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(.black)
        }
        .buttonStyle(.plain)
        .disabled(store.unlockProduct == nil)
    }

    private var manageButton: some View {
        Button("Manage Subscription") {
            Task { await manageSubscriptions() }
        }
        .font(.headline)
    }

    private func manageSubscriptions() async {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
            return
        }
        try? await AppStore.showManageSubscriptions(in: scene)
        await store.refreshEntitlements()
    }
}
```

The Unlock button does not dismiss the sheet. After a purchase during an active month, `entitlement` becomes `.both` and the same sheet shows Manage Subscription.

- [ ] **Step 2: Register the file in `project.pbxproj`**

Build file:

```
A10000000000000000000022 /* PlanView.swift in Sources */ = {isa = PBXBuildFile; fileRef = A20000000000000000000014 /* PlanView.swift */; };
```

File reference:

```
A20000000000000000000014 /* PlanView.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = PlanView.swift; sourceTree = "<group>"; };
```

Add the file reference to the `Teleprompter` group children after `PurchaseCopy.swift`. Add the build file to the app target Sources phase after `PurchaseCopy.swift in Sources`.

- [ ] **Step 3: Open Plan from the editor and the prompter**

`ContentView` already has `@EnvironmentObject private var purchases: PurchaseStore` from Task 4. Add only:

```swift
@State private var showPlan = false
```

Leave the editor `switch` on `PurchaseCopy.editorNotice` under the subtitle. Do not replace it with a single `beforeYouRecord` text.

Change the `StageView` call to pass `showPlan: $showPlan`.

Wrap the `if showStage` / `else` body in a `Group` and attach:

```swift
.sheet(isPresented: $showPlan) {
    PlanView(store: purchases)
}
```

In the editor, change the title into a row:

```swift
HStack {
    Text("Teleprompter")
        .font(.largeTitle.bold())
    Spacer()
    if purchases.isUnlocked {
        Button("Plan") { showPlan = true }
            .font(.headline)
    }
}
```

Add `showPlan: Binding<Bool>` to `StageView` and store it as `@Binding var showPlan: Bool`.

In `StageView.controls`, inside the top `HStack`, after `Spacer()` and before the recording clock, add:

```swift
if !camera.isRecording && countdown == nil && purchases.isUnlocked {
    Button("Plan") { showPlan = true }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityLabel("Plan")
}
```

Plan stays hidden while locked, while recording, and during the countdown. The paywall remains the only purchase screen before a purchase.

- [ ] **Step 4: Show progress while Record waits for entitlements**

In `recordButton`, when `isResolvingEntitlement` is true, show `ProgressView().tint(.white)` instead of the red circle. Set the accessibility label to `"Checking purchase"` in that state. Leave the button able to receive the programmatic `handleRecordTap()` that runs after `refreshEntitlements()`. The existing `isResolvingEntitlement` guard already ignores a second tap.

- [ ] **Step 5: Build**

```bash
xcodebuild -project Teleprompter.xcodeproj -scheme Teleprompter -destination 'generic/platform=iOS Simulator' -quiet build
```

Expected: the build succeeds. Any other `StageView(` call site must pass `showPlan`. A search of the project should find the initializer only in `ContentView`.

---

### Task 6: Listing, help, privacy, and the spec

**Files:**
- Modify: `AppStore/listing.txt`
- Modify: `site/help.html`
- Modify: `site/privacy.html`
- Modify: `docs/superpowers/specs/2026-11-30-paywall-design.md`

**Interfaces:**
- Consumes: the sentences in `PurchaseCopy`. Do not invent a second legal wording.

- [ ] **Step 1: Replace the description paragraph in `AppStore/listing.txt`**

Replace the paragraph that starts "The download is free." with:

```text
The download is free. You can play the script as many times as you want, and practice stays free. The first finished recording is free to save. Save it to Photos or share it before you close it. Record again returns you to the prompter and does not charge you. After that recording, the red Record button requires a purchase. The choices are Unlock for $4.99, paid once, or Teleprompter Monthly for $0.99 a month. Both unlock recording. Unlock is a single payment. Teleprompter Monthly renews each month unless you cancel at least a day before the period ends. Payment is charged to your Apple Account at confirmation. The account is charged for renewal within 24 hours before the period ends. Manage or cancel in Settings. Buying Unlock does not auto-cancel Teleprompter Monthly, and there is no refund. Cancel Teleprompter Monthly in your subscriptions.

Privacy Policy: https://maxhum-sudo.github.io/teleprompter/privacy.html
Terms of Use: https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
```

Keep the privacy and terms links. Leave the promotional text unchanged. Leave the screenshot and header price bars unchanged.

- [ ] **Step 2: Correct the review notes**

In the Paid content paragraph, replace "After the purchase, the sheet closes and Record starts the next recording." with:

```text
After the purchase, the sheet closes. Tap Record again to start the next recording. The purchase does not start recording by itself. Plan, on the editor and on the prompter, shows the purchase that is active. If the purchase was Teleprompter Monthly, Plan also offers Unlock and Manage Subscription. Buying Unlock does not auto-cancel the monthly plan, and there is no refund. Cancel Teleprompter Monthly in your subscriptions.
```

Leave shot-list step 9 as it is. It already says to tap Record after the sheet closes.

- [ ] **Step 3: Update help**

In `site/help.html`, replace the paragraph under Record that begins "The first finished recording is free" with:

```html
<p>Play the script as many times as you want. Practice stays free. The first finished recording is free to save. Save it to Photos, or share it, before you close it. Record again returns to the prompter and does not charge you. After that recording, the red Record button requires a purchase. The choices are Unlock, paid once, or Teleprompter Monthly, which renews until you cancel it in Settings at least a day before the month ends. Both unlock the same recording. If you are on the monthly plan and want the one-time purchase, open Plan, buy Unlock, then choose Manage Subscription and cancel the monthly plan. Buying Unlock does not auto-cancel Teleprompter Monthly, and there is no refund. Cancel it in your subscriptions.</p>
```

- [ ] **Step 4: Update privacy**

In `site/privacy.html`, change the last-updated sentence to December 1, 2026. Replace the Purchases paragraph with:

```html
<p>The download is free. Practice can be repeated as many times as you want. The first finished recording is free to save. Further recording can be unlocked with a one-time purchase or a monthly subscription. The monthly subscription renews until you cancel it in your Apple Account settings. Apple handles the payment. Teleprompter does not receive your card or your Apple Account, and it cannot cancel the subscription for you. The app stores only whether that free recording has been used, and it stores that on the device.</p>
```

- [ ] **Step 5: Update the two superseded spec sentences**

In `docs/superpowers/specs/2026-11-30-paywall-design.md`:

Replace the sentence that says the copy falls back to "$4.99" and "$0.99 a month" while products are loading with: "Buttons show no dollar amount until `Product.displayPrice` arrives, and they stay disabled until that product has loaded."

Replace the out-of-scope bullet "Offering a refund or cancelling a subscription from inside the app" with: "Refunds and cancelling a subscription inside the app. Plan opens Apple's manage-subscriptions sheet. Buying Unlock does not auto-cancel Teleprompter Monthly, and there is no refund. The person cancels Teleprompter Monthly in their subscriptions."

Add this paragraph after "Either entitlement unlocks recording.":

```markdown
A person who already purchased opens Plan from the editor or the prompter. When the current entitlement is the monthly plan, Plan offers the one-time unlock and Manage Subscription. The sheet stays open after Unlock so the person can cancel the renewal. StoreKit does not convert the subscription into the non-consumable and does not credit months already paid.

Before the free recording is spent, and only after the entitlement check has finished, the editor says practice can be repeated, the first finished recording is free to save, and the red Record button requires a purchase only after that recording. Once that recording has been used and recording is still locked, the editor says the free recording has been used and no longer says it is free to save. Playback tells them to save it to Photos or share it, says Record again returns to the prompter without charging, and says the red Record button on the prompter then requires a purchase. The notices name Unlock and Teleprompter Monthly. They show no price, do not call Save a download, and do not say a subscription is the only way to record again. The paywall remains the place that shows the StoreKit price, the subscription length, and the renewal terms.
```

---

### Task 7: Verify

- [ ] **Step 1: Run the unit tests**

```bash
xcodebuild -project Teleprompter.xcodeproj -scheme Teleprompter -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:TeleprompterTests test
```

Substitute an available iPhone simulator name if needed. Expected: `FeatureTests` and `PurchaseTests` pass, including `testPurchaseCopyKeepsPricesOutUntilStoreKitSendsThem` (with the editor-notice cases, `beforeYouRecord`, `afterTheFreeRecording`, and `saveTheFreeRecording`), `testEntitlementRule`, `testACurrentMonthIsTheMonthlyEntitlement`, and `testBuyingUnlockDuringACurrentMonthKeepsBoth`.

- [ ] **Step 2: Build the app**

```bash
xcodebuild -project Teleprompter.xcodeproj -scheme Teleprompter -destination 'generic/platform=iOS Simulator' -quiet build
```

Expected: the build succeeds.

- [ ] **Step 3: Search for the old behavior**

```bash
rg -n '\$4\.99|\$0\.99 a month|free trial|Record starts the next recording' Teleprompter AppStore/listing.txt site docs/superpowers/specs/2026-11-30-paywall-design.md
```

Expected: no matches in `Teleprompter/`, `listing.txt`, `site/`, or the paywall spec. Matches in older plan files and in screenshot notes that name the US price bar are fine. Do not change those artwork notes.

Human steps, not part of the code tasks: in App Store Connect, attach both in-app purchases to this version before submission, replace the copyright placeholder, and leave the marketing URL blank until `site/marketing/` is deployed. A subagent cannot finish those.
