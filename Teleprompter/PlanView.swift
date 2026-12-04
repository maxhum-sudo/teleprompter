import StoreKit
import SwiftUI

struct PlanView: View {
    @ObservedObject var store: PurchaseStore
    @Environment(\.dismiss) private var dismiss

    private let privacyURL = URL(string: "https://maxhum-sudo.github.io/teleprompter/privacy.html")!
    private let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    if store.isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    }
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

                if store.entitlement == .monthly && store.unlockProduct == nil {
                    Button("Try again") {
                        Task {
                            store.clearStatusMessage()
                            await store.loadProducts()
                        }
                    }
                    .font(.headline)
                    .disabled(store.isBusy)
                    .opacity(store.isBusy ? 0.5 : 1)
                }

                Button("Restore Purchases") {
                    Task { _ = await store.restore() }
                }
                .font(.headline)
                .disabled(store.isBusy)
                .opacity(store.isBusy ? 0.5 : 1)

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
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black)
        .foregroundStyle(.white)
        .presentationBackground(Color.black)
        .presentationDragIndicator(.visible)
        .task {
            store.clearStatusMessage()
            await store.loadProducts()
        }
        .onDisappear {
            store.clearStatusMessage()
        }
    }

    private var unlockButton: some View {
        let enabled = store.unlockProduct != nil && !store.isBusy
        return Button {
            guard let product = store.unlockProduct, !store.isBusy else { return }
            Task { _ = await store.purchase(product) }
        } label: {
            Text(PurchaseCopy.unlockTitle(price: store.unlockProduct?.displayPrice))
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(enabled ? Color.white : Color.white.opacity(0.28), in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(Color.black.opacity(enabled ? 1 : 0.45))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var manageButton: some View {
        Button("Manage Subscription") {
            Task { await manageSubscriptions() }
        }
        .font(.headline)
        .disabled(store.isBusy)
        .opacity(store.isBusy ? 0.5 : 1)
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
