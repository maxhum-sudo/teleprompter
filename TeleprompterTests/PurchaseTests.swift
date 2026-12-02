import StoreKit
import StoreKitTest
import XCTest
@testable import Teleprompter

@MainActor
final class PurchaseTests: XCTestCase {
    private var session: SKTestSession!

    override func setUp() async throws {
        let bundled = Bundle.main.url(forResource: "Products", withExtension: "storekit")
            ?? Bundle(for: PurchaseTests.self).url(forResource: "Products", withExtension: "storekit")
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Teleprompter/Products.storekit")
        let url = bundled ?? source
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Missing \(url.path)")
        session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
    }

    override func tearDown() async throws {
        session.clearTransactions()
        session = nil
    }

    func testBothProductsLoadAndANewInstallIsLocked() async throws {
        let store = try await makeReadyStore()
        XCTAssertEqual(store.unlockProduct?.id, PurchaseStore.unlockID)
        XCTAssertEqual(store.monthlyProduct?.id, PurchaseStore.monthlyID)
        XCTAssertFalse(store.unlockProduct?.displayPrice.isEmpty ?? true)
        XCTAssertFalse(store.monthlyProduct?.displayPrice.isEmpty ?? true)
        XCTAssertFalse(store.isUnlocked)
    }

    func testBuyingTheUnlockAllowsRecording() async throws {
        let store = try await makeReadyStore()
        let product = try XCTUnwrap(store.unlockProduct)
        let bought = await store.purchase(product)
        XCTAssertTrue(bought)
        XCTAssertTrue(store.isUnlocked)
        XCTAssertEqual(store.entitlement, .unlock)
        XCTAssertNil(store.statusMessage)
    }

    func testAnExpiredMonthLocksRecordingAgain() async throws {
        let store = try await makeReadyStore()
        let expired = Product.PurchaseOption.purchaseDate(
            Date().addingTimeInterval(-60 * 60 * 24 * 40),
            renewalBehavior: .cancelImmediately
        )
        _ = try await session.buyProduct(identifier: PurchaseStore.monthlyID, options: [expired])
        await store.refreshEntitlements()
        XCTAssertFalse(store.isUnlocked)
        XCTAssertEqual(store.entitlement, .none)
    }

    func testTheOneTimeUnlockSurvivesAnExpiredMonth() async throws {
        let store = try await makeReadyStore()
        let expired = Product.PurchaseOption.purchaseDate(
            Date().addingTimeInterval(-60 * 60 * 24 * 40),
            renewalBehavior: .cancelImmediately
        )
        _ = try await session.buyProduct(identifier: PurchaseStore.monthlyID, options: [expired])
        await store.refreshEntitlements()
        XCTAssertFalse(store.isUnlocked, "An expired month alone must not unlock recording.")
        let bought = await store.purchase(try XCTUnwrap(store.unlockProduct))
        XCTAssertTrue(bought)
        XCTAssertTrue(store.isUnlocked)
        XCTAssertEqual(store.entitlement, .unlock)
    }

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

    func testRestoreWithNoPurchaseStaysLocked() async throws {
        let store = try await makeReadyStore()
        let restored = await store.restore()
        XCTAssertFalse(restored)
        XCTAssertFalse(store.isUnlocked)
        XCTAssertEqual(store.statusMessage, "No purchase was found.")
    }

    func testRestoreFindsTheUnlock() async throws {
        _ = try await session.buyProduct(identifier: PurchaseStore.unlockID)
        let store = try await makeReadyStore()
        if !store.isUnlocked {
            let restored = await store.restore()
            XCTAssertTrue(restored)
        }
        XCTAssertTrue(store.isUnlocked)
        XCTAssertNil(store.statusMessage)
    }

    private func makeReadyStore() async throws -> PurchaseStore {
        let store = PurchaseStore()
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if store.entitlementReady, store.unlockProduct != nil, store.monthlyProduct != nil {
                return store
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let loaded = try? await Product.products(for: [PurchaseStore.unlockID, PurchaseStore.monthlyID])
        XCTFail("Purchases did not load. \(store.statusMessage ?? "no status"). StoreKit returned \(loaded?.map(\.id) ?? []).")
        throw CancellationError()
    }
}
