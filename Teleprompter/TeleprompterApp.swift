import PostHog
import SwiftUI

@main
struct TeleprompterApp: App {
    @StateObject private var purchases: PurchaseStore

    init() {
        let testing = ProcessInfo.processInfo.environment["TELEPROMPTER_TESTS"] == "1"
        if !testing {
            let config = PostHogConfig(
                projectToken: "phc_rc9ZCujct3omXik7Ac9nkFBoaUNfLNwTkGvqbNRx3fsy",
                host: "https://us.i.posthog.com"
            )
            PostHogSDK.shared.setup(config)
        }
        _purchases = StateObject(wrappedValue: PurchaseStore(autostart: !testing))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(purchases)
                .preferredColorScheme(.dark)
        }
    }
}
