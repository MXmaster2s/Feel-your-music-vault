import StoreKitTest
import XCTest
@testable import Feel

/// Runs Feel's real Store against Feel.storekit (the $3.00/month plan with a 1-week free trial).
@MainActor
final class StoreTests: XCTestCase {
    func testTrialPurchaseUnlocksFeel() async throws {
        let session = try SKTestSession(configurationFileNamed: "Feel")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true

        let store = Store()
        await store.load()
        let product = try XCTUnwrap(store.product, "The subscription should load")
        XCTAssertEqual(product.id, "fyi.roh.feel.monthly")
        XCTAssertEqual(product.price, 3.00)
        XCTAssertEqual(store.periodWord, "month")
        XCTAssertEqual(store.trialLength, "7-day", "New subscribers should see the 7-day free trial")
        XCTAssertFalse(store.isSubscribed, "Feel starts locked")

        await store.purchase()
        XCTAssertTrue(store.isSubscribed, "Starting the trial unlocks Feel")

        // After the trial is used up, the same Apple Account is no longer offered a new trial.
        let fresh = Store()
        await fresh.load()
        XCTAssertNil(fresh.trialLength)
        XCTAssertTrue(fresh.isSubscribed)
    }
}
