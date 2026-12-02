# Review acknowledgement Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make build 4’s free-then-paid terms a sheet the user must acknowledge, put the subscription disclosures above the paywall buttons, and make the review notes, editor screenshots, and live privacy page match that build.

**Architecture:** `PurchaseCopy` decides when the acknowledgement sheet is required and which existing paragraph it shows. `ContentView` presents that sheet over the editor and removes the More info control. `PaywallView` keeps the same purchase buttons, with the renewal terms and the privacy and terms links above them. The App Store name, product ids, and the privacy URL string stay as they are. Only the editor screenshots change. The privacy page is published to the URL the app already uses.

**Tech Stack:** SwiftUI, StoreKit 2, iOS 17, XCTest, `xcodebuild`, Python, GitHub Pages.

## Global Constraints

- Do not commit unless the user asks.
- The in-app title stays `VidTeleprompter`. Do not change `CFBundleDisplayName` or the App Store name.
- Product ids stay `com.teleprompter.mvp.unlock` and `com.teleprompter.mvp.monthly`.
- Prices on a control come only from `Product.displayPrice`. No "$4.99" or "$0.99" fallback in the app.
- Do not use the words "free trial".
- Do not invent a second legal wording. The sheet uses `PurchaseCopy.beforeYouRecord` or `PurchaseCopy.afterTheFreeRecording`.
- The sheet cannot be dismissed by dragging or by tapping outside. The only control is "I understand".
- Show the sheet only after the entitlement check has finished, only while recording is locked, and only until the user has acknowledged it.
- Before the free recording is spent, the sheet uses `beforeYouRecord`. After it is spent, the sheet uses `afterTheFreeRecording`.
- The paywall is only reached after the free recording is spent. Its body uses `afterTheFreeRecording`. It must not say the first recording is still free.
- Privacy policy URL stays `https://maxhum-sudo.github.io/teleprompter/privacy.html`.
- Terms URL stays `https://www.apple.com/legal/internet-services/itunes/dev/stdeula/`.
- Keep both of those links in `AppStore/listing.txt`.
- Do not redraw `header.png`, `search-results.png`, or the `01-read-on-camera` screenshots. Do not change the price bars.
- Leave the Marketing URL blank. `https://maxhum-sudo.github.io/teleprompter/marketing/` returns 404.

---

### Task 1: Acknowledgement rule

**Files:**
- Modify: `Teleprompter/PurchaseCopy.swift`
- Test: `TeleprompterTests/FeatureTests.swift`

**Interfaces:**
- Consumes: `PurchaseCopy.beforeYouRecord`, `PurchaseCopy.afterTheFreeRecording`
- Produces:
  - `PurchaseCopy.shouldAcknowledgeTerms(entitlementReady: Bool, isUnlocked: Bool, hasAcknowledged: Bool) -> Bool`
  - `PurchaseCopy.acknowledgementCopy(hasUsedFreeRecording: Bool) -> String`

- [ ] **Step 1: Write the failing test**

Add this test to `TeleprompterTests/FeatureTests.swift`, next to `testPurchaseCopyKeepsPricesOutUntilStoreKitSendsThem`:

```swift
func testFreeThenPaidTermsRequireAcknowledgement() {
    XCTAssertFalse(PurchaseCopy.shouldAcknowledgeTerms(entitlementReady: false, isUnlocked: false, hasAcknowledged: false))
    XCTAssertFalse(PurchaseCopy.shouldAcknowledgeTerms(entitlementReady: true, isUnlocked: true, hasAcknowledged: false))
    XCTAssertFalse(PurchaseCopy.shouldAcknowledgeTerms(entitlementReady: true, isUnlocked: false, hasAcknowledged: true))
    XCTAssertTrue(PurchaseCopy.shouldAcknowledgeTerms(entitlementReady: true, isUnlocked: false, hasAcknowledged: false))
    XCTAssertEqual(PurchaseCopy.acknowledgementCopy(hasUsedFreeRecording: false), PurchaseCopy.beforeYouRecord)
    XCTAssertEqual(PurchaseCopy.acknowledgementCopy(hasUsedFreeRecording: true), PurchaseCopy.afterTheFreeRecording)
    XCTAssertFalse(PurchaseCopy.acknowledgementCopy(hasUsedFreeRecording: false).lowercased().contains("free trial"))
    XCTAssertFalse(PurchaseCopy.acknowledgementCopy(hasUsedFreeRecording: true).contains("free to save"))
}
```

- [ ] **Step 2: Run the test and confirm it fails to compile**

Run:

```bash
xcodebuild -project Teleprompter.xcodeproj -scheme Teleprompter -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:TeleprompterTests/FeatureTests/testFreeThenPaidTermsRequireAcknowledgement test
```

If that destination does not exist, run `xcrun simctl list devices available`, pick an available iPhone, and substitute its name. Expected: the test fails because `shouldAcknowledgeTerms` does not exist.

- [ ] **Step 3: Add the two functions**

Add this inside `enum PurchaseCopy` in `Teleprompter/PurchaseCopy.swift`, after `editorNotice`:

```swift
static func shouldAcknowledgeTerms(entitlementReady: Bool, isUnlocked: Bool, hasAcknowledged: Bool) -> Bool {
    entitlementReady && !isUnlocked && !hasAcknowledged
}

static func acknowledgementCopy(hasUsedFreeRecording: Bool) -> String {
    hasUsedFreeRecording ? afterTheFreeRecording : beforeYouRecord
}
```

- [ ] **Step 4: Run the same test command**

Expected: `testFreeThenPaidTermsRequireAcknowledgement` passes.

---

### Task 2: Blocking sheet on the editor

**Files:**
- Modify: `Teleprompter/ContentView.swift`

**Interfaces:**
- Consumes: `PurchaseCopy.shouldAcknowledgeTerms(entitlementReady:isUnlocked:hasAcknowledged:)`, `PurchaseCopy.acknowledgementCopy(hasUsedFreeRecording:)`
- Produces: the editor shows the paste instructions with no More info control. While the rule returns true, a sheet titled "Before you record" blocks the editor until "I understand".

- [ ] **Step 1: Replace the editor instructions and add the sheet**

In `ContentView`, add this stored property next to `hasUsedFreeRecording`:

```swift
@AppStorage("hasAcknowledgedFreeRecordingTerms") private var hasAcknowledgedFreeRecordingTerms = false
```

Delete `@State private var purchaseInfoExpanded`.

Delete `purchaseNotice` and replace `editorInstructions` with:

```swift
private var editorInstructions: some View {
    Text("Paste your script into the text box below by long pressing. The script scrolls over the front camera while you record. After recording, you can save the video or retake it.")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
}

private var showAcknowledgement: Binding<Bool> {
    Binding(
        get: {
            PurchaseCopy.shouldAcknowledgeTerms(
                entitlementReady: purchases.entitlementReady,
                isUnlocked: purchases.isUnlocked,
                hasAcknowledged: hasAcknowledgedFreeRecordingTerms
            )
        },
        set: { _ in }
    )
}
```

On the editor `VStack`, after `.toolbar { ... }`, add:

```swift
.sheet(isPresented: showAcknowledgement) {
    TermsAcknowledgement(
        text: PurchaseCopy.acknowledgementCopy(hasUsedFreeRecording: hasUsedFreeRecording)
    ) {
        hasAcknowledgedFreeRecordingTerms = true
    }
    .interactiveDismissDisabled(true)
    .presentationDragIndicator(.hidden)
}
```

Disable Start while the sheet is required. Change the Start button's `.disabled(!canStart)` to:

```swift
.disabled(!canStart || showAcknowledgement.wrappedValue)
```

Add this private view at the bottom of `ContentView.swift`, after `ShareSheet`:

```swift
private struct TermsAcknowledgement: View {
    let text: String
    let onAcknowledge: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Before you record")
                .font(.largeTitle.bold())
            Text(text)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onAcknowledge) {
                Text("I understand")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.black)
            }
            .buttonStyle(.plain)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black)
        .foregroundStyle(.white)
        .presentationBackground(Color.black)
    }
}
```

- [ ] **Step 2: Build**

```bash
xcodebuild -project Teleprompter.xcodeproj -scheme Teleprompter -destination 'generic/platform=iOS Simulator' -quiet build
```

Expected: the build succeeds. A search of `Teleprompter/` finds no `More info` and no `purchaseInfoExpanded`.

---

### Task 3: Paywall disclosures above the buttons

**Files:**
- Modify: `Teleprompter/PaywallView.swift`

**Interfaces:**
- Consumes: `PurchaseCopy.afterTheFreeRecording`, `PurchaseCopy.sameAccess`, `PurchaseCopy.unlockDoesNotCancel`, `PurchaseCopy.subscriptionTerms`
- Produces: a paywall whose body is true after the free recording, with the renewal terms and both links above the purchase buttons.

- [ ] **Step 1: Replace the paywall stack**

In `PaywallView.body`, replace the contents of the `VStack` with this order. Keep `ScrollView`, padding, black background, and `purchaseButton`.

```swift
HStack {
    Spacer()
    Button("Close") { dismiss() }
        .font(.headline)
}

Text("Keep recording")
    .font(.largeTitle.bold())
Text(PurchaseCopy.afterTheFreeRecording)
    .font(.subheadline)
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)

Text(PurchaseCopy.sameAccess)
    .font(.subheadline)
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)

Text(PurchaseCopy.unlockDoesNotCancel)
    .font(.subheadline)
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)

Text(PurchaseCopy.subscriptionTerms)
    .font(.footnote)
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)

HStack(spacing: 16) {
    Link("Privacy Policy", destination: privacyURL)
    Link("Terms of Use", destination: termsURL)
}
.font(.footnote)

if let statusMessage = store.statusMessage {
    Text(statusMessage)
        .font(.footnote)
        .foregroundStyle(.red)
        .fixedSize(horizontal: false, vertical: true)
}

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

if store.unlockProduct == nil || store.monthlyProduct == nil {
    Button("Try again") {
        Task { await store.loadProducts() }
    }
    .font(.headline)
}

Button("Restore Purchases") {
    Task {
        if await store.restore() {
            onUnlocked()
        }
    }
}
.font(.headline)
```

- [ ] **Step 2: Confirm the old sentence is gone**

```bash
rg -n 'Your first recording is free' Teleprompter
```

Expected: no matches.

- [ ] **Step 3: Build**

```bash
xcodebuild -project Teleprompter.xcodeproj -scheme Teleprompter -destination 'generic/platform=iOS Simulator' -quiet build
```

Expected: the build succeeds.

---

### Task 4: Review notes for the new editor

**Files:**
- Modify: `AppStore/listing.txt`

**Interfaces:**
- Consumes: the editor title `VidTeleprompter`, the paste instructions, and the "I understand" sheet from Task 2. The paywall from Task 3.
- Produces: review notes and a shot list that describe that first screen. The description’s Privacy Policy and Terms of Use links stay.

- [ ] **Step 1: Replace the review notes and the shot list**

In `AppStore/listing.txt`, replace the block that begins `Teleprompter is a camera teleprompter` and runs through the end of the shot list with:

```text
The app is a camera teleprompter for people who record themselves on iPhone: creators, students, presenters, and anyone reading a script to camera. The problem it solves is reading a script while looking into the lens. The script scrolls over the front camera, near the lens. The saved video is only the camera image. The words stay on the glass and are not burned into the file.

No login is required. A sample script is already in the editor on first launch. There is no sample file to import. The on-screen title is VidTeleprompter.

1. Launch the app. While recording is locked, a sheet titled Before you record appears over the editor. It says practice can be repeated as many times as you want, the first finished recording is free to save, and that after that recording the red Record button requires a purchase. The choices named are Unlock, paid once, and Teleprompter Monthly, which renews until cancelled. Tap I understand. Dragging the sheet does not dismiss it. The sheet does not appear again after that tap.
2. The editor is then visible. The title is VidTeleprompter. The text under the title is: Paste your script into the text box below by long pressing. The script scrolls over the front camera while you record. After recording, you can save the video or retake it. The text box contains the sample script.
3. Allow Camera and Microphone when iOS asks. Camera is required to record. If Microphone is denied, the app still records and shows that the video will be silent.
4. Edit the script if you want, then tap Start. Start stays off until the script has text. Start also stays off while the acknowledgement sheet is up.
5. The front camera fills the screen. The script sits near the top, close to the lens.
6. Before recording, use Speed and Size. Tap Play to scroll, or drag the script to move through it. Dragging pauses the scroll. The curved arrow returns to the start.
7. Tap the red Record button. A 3-2-1 countdown plays, then recording starts and the script scrolls. Tap the stop square, or Close, to finish. Tapping Record or Close during the countdown cancels it.
8. Playback appears. Tap Save to Photos and allow adding to Photos, or tap Share. Record again returns to the prompter. Close returns to the editor. Closing without saving discards that take. The script, size, and speed stay on the device.

Purchases use Apple In-App Purchase. There is no account system, server, analytics, advertising, AI service, or third-party SDK. Camera, microphone, saving to Photos, and purchases use Apple frameworks only. The script and settings stay on the device.

Account registration, login, and account deletion: not applicable. The app does not create accounts.
User-generated content shared with other people: none. There is no feed, profile, or social feature, so there is no reporting or blocking mechanism.
Paid content and In-App Purchase: the download is free. Practice is free. The first finished recording is free, including save and share. The next tap on Record shows two purchases: Unlock once for $4.99 (com.teleprompter.mvp.unlock) or Teleprompter Monthly for $0.99 (com.teleprompter.mvp.monthly). The renewal terms, the Privacy Policy link, and the Terms of Use link are above those buttons. The sheet does not say the first recording is still free. Restore Purchases is on that sheet. To reach it, record once, stop, return to the prompter, and tap Record again. Use a Sandbox Apple Account to complete a purchase. After the purchase, the sheet closes. Tap Record again to start the next recording. The purchase does not start recording by itself. Plan, on the editor and on the prompter, shows the purchase that is active. If the purchase was Teleprompter Monthly, Plan also offers Unlock and Manage Subscription. Buying Unlock does not auto-cancel the monthly plan, and there is no refund. Cancel Teleprompter Monthly in your subscriptions.

The app functions the same in every region. There is no region-locked feature, content, or remote configuration.

The app is not in a regulated industry and does not include protected third-party material. The only text on first launch is our sample script, plus the acknowledgement sheet.
---

Screen recording shot list (physical iPhone, latest iOS, start with the app closed):
1. Launch the app. Tap I understand on the Before you record sheet. Show the editor titled VidTeleprompter, the paste instructions, and the sample script.
2. Tap Start and allow Camera and Microphone.
3. Show Speed, Size, Play, and a drag through the script.
4. Tap Record, let the 3-2-1 countdown finish, read a few lines, then stop.
5. On playback, tap Save to Photos and allow Photos access, then show the Saved state. Optionally open Share and dismiss it.
6. Tap Close to return to the editor. The acknowledgement sheet does not return.
7. Tap Start again and move the script. No purchase appears.
8. Tap Record. The paywall appears instead of a countdown. The renewal terms, Privacy Policy, and Terms of Use are above the buttons. The buttons offer Unlock for $4.99 (com.teleprompter.mvp.unlock) and Teleprompter Monthly for $0.99 (com.teleprompter.mvp.monthly), plus Restore Purchases.
9. Complete a sandbox purchase. The sheet closes. Tap Record to start the second recording.

Do not include account or content-reporting steps. Those features are not in the app. Include the acknowledgement and the paywall steps above.
```

Leave the description’s Privacy Policy and Terms of Use links where they are.

- [ ] **Step 2: Check the notes mention the new editor**

```bash
rg -n 'VidTeleprompter|I understand|Before you record' AppStore/listing.txt
```

Expected: each of those strings appears in the review notes or the shot list.

---

### Task 5: Replace the editor screenshots

**Files:**
- Modify: `AppStore/creative/source/editor-6.9.png`
- Modify: `AppStore/creative/source/editor-6.3.png`
- Modify: `AppStore/iphone-6.9/02-write-the-script.png`
- Modify: `AppStore/iphone-6.3/02-write-the-script.png`
- Modify: `AppStore/iphone-6.9/02-write-the-script-caption.png`
- Modify: `AppStore/iphone-6.3/02-write-the-script-caption.png`

**Interfaces:**
- Consumes: the editor from Task 2, after "I understand" has been tapped.
- Produces: those six files show VidTeleprompter and the paste instructions. `01-read-on-camera` files, `header.png`, and `search-results.png` are untouched.

- [ ] **Step 1: Capture the editor**

Boot an iPhone 16 Pro Max simulator (1320 × 2868). Run the app, tap I understand, and screenshot the editor with the sample script visible. Save that capture as `AppStore/creative/source/editor-6.9.png`.

Boot an iPhone 16 Pro simulator (1206 × 2622). Repeat the capture and save it as `AppStore/creative/source/editor-6.3.png`.

Copy those captures onto the bare screenshot slots:

```bash
cp AppStore/creative/source/editor-6.9.png AppStore/iphone-6.9/02-write-the-script.png
cp AppStore/creative/source/editor-6.3.png AppStore/iphone-6.3/02-write-the-script.png
```

Confirm the pixel sizes:

```bash
sips -g pixelWidth -g pixelHeight AppStore/iphone-6.9/02-write-the-script.png AppStore/iphone-6.3/02-write-the-script.png
```

Expected: 1320 × 2868 and 1206 × 2622.

- [ ] **Step 2: Rebuild only the write captions**

Run this from the repo root. It calls `screenshot("write")` only. Do not call `header()` or `search()`.

```bash
python3 - << 'PY'
import importlib.util
spec = importlib.util.spec_from_file_location(
    "render_creative",
    "/Users/max/Documents/Teleprompter/AppStore/render_creative.py",
)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
shot = mod.screenshot("write")
mod.save(shot, f"{mod.ROOT}/iphone-6.9/02-write-the-script-caption.png")
mod.save(
    shot.resize((1206, 2622), mod.Image.Resampling.LANCZOS),
    f"{mod.ROOT}/iphone-6.3/02-write-the-script-caption.png",
)
PY
```

Expected: the script prints the two caption paths and their sizes, 1320 × 2868 and 1206 × 2622. `header.png`, `search-results.png`, and the `01-read-on-camera` files keep their previous modification times.

---

### Task 6: Publish the privacy page

**Files:**
- Modify: the GitHub Pages copy of `site/privacy.html` that serves `https://maxhum-sudo.github.io/teleprompter/privacy.html`

**Interfaces:**
- Consumes: the current `site/privacy.html` in this workspace. It is dated December 1, 2026, and it has a Purchases section.
- Produces: that same URL returns the Purchases section. The URL string in `PaywallView.swift`, `PlanView.swift`, and `AppStore/listing.txt` stays unchanged.

- [ ] **Step 1: Publish the existing page**

This workspace is not a git repository. Copy `site/privacy.html` to the GitHub Pages site that already serves `https://maxhum-sudo.github.io/teleprompter/privacy.html`, and publish that site. Do not change the URL in the app or in `AppStore/listing.txt`. Do not edit the contact address while publishing.

- [ ] **Step 2: Verify the live page**

```bash
curl -fsSL https://maxhum-sudo.github.io/teleprompter/privacy.html | rg -n 'December 1, 2026|Purchases|one-time purchase'
```

Expected: the live page contains `December 1, 2026`, a Purchases heading, and `one-time purchase`. The page that is live today is dated November 19, 2026, and has no Purchases section. That older page is what this step replaces.

---

### Task 7: Verify

- [ ] **Step 1: Run the unit tests**

```bash
xcodebuild -project Teleprompter.xcodeproj -scheme Teleprompter -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:TeleprompterTests test
```

Substitute an available iPhone simulator name if needed. Expected: `FeatureTests` and `PurchaseTests` pass, including `testFreeThenPaidTermsRequireAcknowledgement`.

- [ ] **Step 2: Search for the removed editor control and the old paywall sentence**

```bash
rg -n 'More info|Less info|Your first recording is free' Teleprompter AppStore/listing.txt
```

Expected: no matches.

Human steps, not part of the code tasks: in App Store Connect, paste the updated review notes, upload the six replaced screenshot files, attach both in-app purchases to this version, and leave the Marketing URL blank.
