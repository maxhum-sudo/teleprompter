import SwiftUI

@main
struct TeleprompterApp: App {
    @StateObject private var purchases: PurchaseStore

    init() {
        let testing = ProcessInfo.processInfo.environment["TELEPROMPTER_TESTS"] == "1"
        Analytics.start(testing: testing)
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
