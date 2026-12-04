import StoreKit
import SwiftUI

struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: PurchaseStore
    let onUnlocked: () -> Void
    @State private var didUnlock = false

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

                Text("Keep recording")
                    .font(.largeTitle.bold())

                optionCard(
                    name: PurchaseCopy.payOnceName,
                    symbol: "infinity",
                    price: PurchaseCopy.cardPrice(displayPrice: store.unlockProduct?.displayPrice, perMonth: false),
                    cadence: PurchaseCopy.payOnceCadence,
                    points: PurchaseCopy.payOncePoints,
                    filled: true,
                    enabled: store.unlockProduct != nil && !store.isBusy
                ) {
                    buy(store.unlockProduct)
                }

                optionCard(
                    name: PurchaseCopy.payMonthlyName,
                    symbol: "calendar",
                    price: PurchaseCopy.cardPrice(displayPrice: store.monthlyProduct?.displayPrice, perMonth: true),
                    cadence: PurchaseCopy.payMonthlyCadence,
                    points: PurchaseCopy.payMonthlyPoints,
                    filled: false,
                    enabled: store.monthlyProduct != nil && !store.isBusy
                ) {
                    buy(store.monthlyProduct)
                }

                if let statusMessage = store.statusMessage {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if store.unlockProduct == nil || store.monthlyProduct == nil {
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
                    Task {
                        if await store.restore() {
                            notifyUnlocked()
                        }
                    }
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
        .onChange(of: store.isUnlocked, initial: true) { _, unlocked in
            if unlocked {
                notifyUnlocked()
            }
        }
    }

    private func optionCard(
        name: String,
        symbol: String,
        price: String?,
        cadence: String,
        points: [String],
        filled: Bool,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let ink = filled ? Color.black : Color.white
        let muted = ink.opacity(enabled ? 0.62 : 0.4)
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: symbol)
                        .font(.title3.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(ink.opacity(filled ? 0.08 : 0.12), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .font(.headline)
                        if let price {
                            Text(price)
                                .font(.title2.bold())
                        } else {
                            ProgressView()
                                .controlSize(.small)
                                .tint(ink)
                        }
                        Text(cadence)
                            .font(.caption)
                            .foregroundStyle(muted)
                    }
                    Spacer(minLength: 8)
                }
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(points, id: \.self) { point in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•")
                                .foregroundStyle(muted)
                            Text(point)
                                .font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                filled ? (enabled ? Color.white : Color.white.opacity(0.28)) : Color.white.opacity(enabled ? 0.14 : 0.08),
                in: RoundedRectangle(cornerRadius: 16)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.white.opacity(filled ? 0 : 0.18), lineWidth: 1)
            )
            .foregroundStyle(ink.opacity(enabled ? 1 : 0.45))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(optionLabel(name: name, price: price, cadence: cadence, points: points))
    }

    private func optionLabel(name: String, price: String?, cadence: String, points: [String]) -> String {
        ([name, price, cadence].compactMap { $0 } + points).joined(separator: ". ")
    }

    private func buy(_ product: Product?) {
        guard let product, !store.isBusy else { return }
        Task {
            if await store.purchase(product) {
                notifyUnlocked()
            }
        }
    }

    private func notifyUnlocked() {
        guard !didUnlock else { return }
        didUnlock = true
        onUnlocked()
    }
}
