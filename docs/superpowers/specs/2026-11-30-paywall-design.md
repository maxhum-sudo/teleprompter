# Paywall after the first recording

The App Store download is free. Practice is free. The first finished recording is free, including save and share. The next time the person taps Record, they choose a $4.99 one-time unlock or a $0.99 monthly subscription.

## Products

The app price in App Store Connect is Free. The $0.99 already entered there is the download price and charges before any recording. It has to be replaced by these in-app purchases. Creating them, the subscription group, and the Free price is done in App Store Connect. The app cannot do that itself.

| Product | Kind | Price | Product id |
| --- | --- | --- | --- |
| Unlock | Non-consumable | $4.99 | `com.teleprompter.mvp.unlock` |
| Teleprompter Monthly | Auto-renewable, 1 month | $0.99 | `com.teleprompter.mvp.monthly` |

Teleprompter Monthly belongs to a subscription group named Teleprompter. Unlock is a non-consumable and is not part of that group. Display names in App Store Connect are Unlock and Teleprompter Monthly.

Buttons show `Product.displayPrice` from StoreKit, so a region other than the United States shows Apple’s local price. Buttons show no dollar amount until `Product.displayPrice` arrives, and they stay disabled until that product has loaded.

## What stays free

These never show the paywall:

- Opening the app and editing the script
- Tapping Start
- Speed, size, play, drag, and returning the script to the start
- The countdown, and cancelling it
- Saving, sharing, or discarding the free recording

## When the free recording is used

The free recording is used at the moment a recording finishes successfully and the playback screen appears (`CameraRecorder.finishedURL` is set). A cancelled countdown does not count. A recording that fails and never reaches playback does not count.

The flag is `hasUsedFreeRecording` in `UserDefaults` (`@AppStorage`). It is set to true when playback appears and is never cleared by the app. Deleting and reinstalling the app resets it, which matches a fresh install. The flag is not an entitlement. Payment state comes only from StoreKit.

## When the paywall appears

`recordTapped` checks before it starts a countdown:

1. If a recording or a countdown is already running, the button keeps its current stop and cancel behavior.
2. If the entitlement check is still in progress, the tap waits for it. The paywall does not open on a guess.
3. If StoreKit reports an active unlock or an active monthly subscription, the countdown starts as it does today.
4. If `hasUsedFreeRecording` is false, the countdown starts. That is the free recording.
5. Otherwise the paywall sheet opens. No countdown starts.

Record again on the playback screen only returns to the prompter, as it does today. The paywall waits for the next Record tap. After a successful purchase the sheet closes. Recording does not start by itself. The person taps Record again.

Either entitlement unlocks recording. Owning the one-time unlock keeps recording unlocked after a subscription expires. An expired subscription with no unlock returns the person to the paywall. The used-recording flag stays true.

A person who already purchased opens Plan from the editor or the prompter. When the current entitlement is the monthly plan, Plan offers the one-time unlock and Manage Subscription. The sheet stays open after Unlock so the person can cancel the renewal. StoreKit does not convert the subscription into the non-consumable and does not credit months already paid.

Before the free recording is spent, and only after the entitlement check has finished, the editor says practice can be repeated, the first finished recording is free to save, and the red Record button requires a purchase only after that recording. Once that recording has been used and recording is still locked, the editor says the free recording has been used and no longer says it is free to save. Playback tells them to save it to Photos or share it, says Record again returns to the prompter without charging, and says the red Record button on the prompter then requires a purchase. The notices name Unlock and Teleprompter Monthly. They show no price, do not call Save a download, and do not say a subscription is the only way to record again. The paywall remains the place that shows the StoreKit price, the subscription length, and the renewal terms.

## Purchase flow

A `PurchaseStore` (`ObservableObject`, StoreKit 2) owns the products, the purchase calls, and the entitlement.

- On launch it loads both product ids and refreshes `Transaction.currentEntitlements`.
- It listens to `Transaction.updates`, finishes verified transactions, and refreshes entitlements.
- Unlock is entitled when a verified transaction for `com.teleprompter.mvp.unlock` is current.
- Monthly is entitled when a verified transaction for `com.teleprompter.mvp.monthly` is current. StoreKit omits expired subscriptions from current entitlements.
- Unverified transactions do not unlock recording.
- Purchase uses `product.purchase()`. Success finishes the verified transaction and closes the sheet. User cancellation leaves the sheet open. A pending purchase (Ask to Buy) leaves the sheet open and shows that the purchase is waiting for approval. A failed purchase shows the error and leaves the sheet open.
- Restore Purchases calls `AppStore.sync()`, then refreshes current entitlements. If an entitlement appears, the sheet closes. If none appears, the sheet says no purchase was found.

The Xcode project lists source files by hand. New Swift files are added to the Teleprompter group and the app target the same way `ContentView.swift` is.

Local testing uses a StoreKit configuration file, `Teleprompter/Products.storekit`, with the same two product ids and prices. The shared scheme references it so Run in Xcode uses the local store.

## Paywall sheet

The sheet matches the app: black background, white type, white primary button, plain secondary button.

- Title: Keep recording
- Body: Your first recording is free. Unlock recording to keep going.
- Primary button: Unlock for [display price]
- Secondary button: [display price] a month
- Restore Purchases as a text button
- A line for load errors, purchase errors, pending approval, and a missing restore, in footnote type
- Subscription terms, always visible: Teleprompter Monthly renews each month until it is cancelled. Payment is charged to the Apple Account. Manage or cancel in Settings at least a day before the period ends.
- A link to the privacy policy: `https://maxhum-sudo.github.io/teleprompter/privacy.html`
- A link to Apple’s standard terms: `https://www.apple.com/legal/internet-services/itunes/dev/stdeula/`

## Copy outside the app

`AppStore/listing.txt`

- The description names the free first recording, the $4.99 unlock, and the $0.99 monthly subscription, plus the privacy and terms links. App Review requires that subscription information in the description.
- Promotional text stays about reading on camera. It does not mention price.
- App Review notes replace “Paid content and In-App Purchase: none.” They say the download is free, practice is free, the first finished recording is free, and the next Record tap shows the two purchases. They name both product ids. They tell the reviewer to record once, stop, return to the prompter, and tap Record again.
- The shot list adds those steps after the first recording’s playback. The line that says not to include a purchase step is removed.

`site/privacy.html`

- A Purchases section: payment is handled by Apple, Teleprompter does not receive the card or the Apple Account, and the app stores only whether the free recording has been used, on the device. Update the “last updated” date to November 30, 2026.

`site/help.html`

- One short paragraph under Record: the first finished recording is free, practice stays free, and the next recording offers a one-time unlock or a monthly subscription.

## Out of scope

- Accounts, a server, or receipt validation outside StoreKit
- A free trial period measured in days
- Changing speed, size, or the editor behind the paywall
- Starting a recording automatically after purchase
- Refunds and cancelling a subscription inside the app. Plan opens Apple's manage-subscriptions sheet. Buying Unlock does not auto-cancel Teleprompter Monthly, and there is no refund. The person cancels Teleprompter Monthly in their subscriptions.
