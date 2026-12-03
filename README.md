# VidTeleprompter

An iPhone teleprompter. Paste a script, read it over the front camera, and record. The first finished recording is free; further recording is an Unlock purchase or Teleprompter Monthly.

## PostHog analytics

Product analytics are optional. The PostHog iOS SDK is already in the Xcode project. The project API key is **not** stored in source.

### Add the API key

1. In PostHog, copy the project API key (`phc_…`).
2. Copy `Config/PostHog.local.xcconfig.example` to `Config/PostHog.local.xcconfig`.
3. Set `POSTHOG_API_KEY` to that key.
4. Leave `POSTHOG_HOST` on the US cloud, or switch it to the EU host:

```
POSTHOG_HOST = https:/$()/eu.i.posthog.com
```

(`//` is a comment in `.xcconfig`, so the host is written with `$()`.)

5. Build and run. `Teleprompter/Info.plist` reads `POSTHOG_API_KEY` and `POSTHOG_HOST` from those build settings.

If the key is missing, blank, still a placeholder, or an unresolved `$(POSTHOG_API_KEY)`, analytics never starts. Capture calls no-op and the app does not crash.

A project token was previously hardcoded in `TeleprompterApp.swift` and is in git history. Put a **new** key in `PostHog.local.xcconfig` and rotate the old one in PostHog.

Archive and CI machines also need `Config/PostHog.local.xcconfig`. A clean checkout has an empty key, so a Release archive built without that file ships with analytics off.

UI tests and unit tests set `TELEPROMPTER_TESTS=1`, which also skips setup.

### Events

| Event | When it fires | Properties |
| --- | --- | --- |
| `app_opened` | Once at launch, after a successful PostHog setup | — |
| `onboarding_completed` | Defined on the wrapper; not fired. There is no onboarding flow. | — |
| `script_created` | First time Start is used with a non-sample script | `source`: `typed` / `pasted` / `ai`; `character_count` |
| `ai_script_generated` | Defined on the wrapper; not fired. The app has no AI generation yet. | `character_count` |
| `recording_started` | Recording actually starts after the countdown | `is_free_recording` |
| `recording_completed` | A recording reaches the playback screen | `duration_seconds`, `is_free_recording` |
| `recording_exported` | Save to Photos succeeds | `destination`: `photos` |
| `recording_shared` | The share sheet is presented | — |
| `paywall_viewed` | The paywall sheet appears | `placement`, `trigger` |
| `purchase_started` | StoreKit `purchase()` is called | `product_id`, `period` |
| `purchase_completed` | StoreKit reports a verified purchase | `product_id`, `period` |
| `trial_started` | A completed purchase is an introductory free trial | `product_id`, `period` |
| `purchase_failed` | Verification fails, Ask to Buy is pending, or StoreKit throws | `product_id`, `reason` |
| `purchase_cancelled` | The person dismisses the system purchase sheet | `product_id` |
| `restore_purchases` | Restore Purchases finishes | `found_purchase` |

Script text, video, and payment details are never sent. Session replay and element autocapture stay off.

People stay anonymous until StoreKit has an `originalID`. The lifetime Unlock id is preferred over the monthly id. That value is used as `app_store_<id>` so reinstalls can join the same subscriber. After that identify, `subscription_status` (`none` / `monthly` / `unlock` / `both`) and `is_unlocked` are person properties. Before a purchase they are only super properties on events.

### Opt out

Paywall and Plan include a **Share analytics** toggle. It persists in `UserDefaults` as `analyticsOptedOut` and calls PostHog `optOut()` / `optIn()`.
