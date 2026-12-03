import StoreKit
import SwiftUI

struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: PurchaseStore
    var placement = "record_button"
    var trigger = "free_recording_used"
    let onUnlocked: () -> Void

    private let privacyURL = URL(string: "https://maxhum-sudo.github.io/teleprompter/privacy.html")!
    private let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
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

                AnalyticsPrivacyToggle()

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
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black)
        .foregroundStyle(.white)
        .presentationBackground(Color.black)
        .presentationDragIndicator(.visible)
        .onAppear {
            Analytics.paywallViewed(placement: placement, trigger: trigger)
        }
    }

    private func purchaseButton(title: String, filled: Bool, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    filled ? (enabled ? Color.white : Color.white.opacity(0.28)) : Color.white.opacity(enabled ? 0.14 : 0.08),
                    in: RoundedRectangle(cornerRadius: 14)
                )
                .foregroundStyle(filled ? Color.black : Color.white.opacity(enabled ? 1 : 0.45))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func buy(_ product: Product?) {
        guard let product else { return }
        Task {
            if await store.purchase(product) {
                onUnlocked()
            }
        }
    }
}
