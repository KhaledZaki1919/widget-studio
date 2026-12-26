import Foundation
import StoreKit
import StoreKitTest
import Testing
import WidgetKitCore
@testable import WidgetStudio

/// Purchases through StoreKit's local test environment (ADR-048). The prices in `WidgetStudioPro.storekit` are fixtures:
/// they exist only in the test bundle and say nothing about the App Store.
@MainActor
@Suite(.serialized)
final class ProStoreTests {
    private let session: SKTestSession
    private let folder: URL
    private let location: StoreLocation

    init() throws {
        let url = try #require(Bundle(for: ProStoreTests.self).url(forResource: "WidgetStudioPro", withExtension: "storekit"))
        session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        session.storefront = "USA"
        session.locale = Locale(identifier: "en_US")
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        location = StoreLocation(directory: folder, appGroupID: "group.test", source: .compiled)
    }

    deinit {
        session.clearTransactions()
        session.resetToDefaultState()
        try? FileManager.default.removeItem(at: folder)
    }

    private func store() async throws -> ProStore {
        let store = ProStore(location: location)
        try await until("catalog") { store.catalog == .ready && store.membership.isKnown }
        return store
    }

    private func until(_ what: String, seconds: Double = 12, _ condition: () async -> Bool) async throws {
        let end = Date.now.addingTimeInterval(seconds)
        while Date.now < end {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        Issue.record("timed out waiting for \(what)")
        throw CancellationError()
    }

    private func buy(_ plan: ProPlan, _ store: ProStore, confirmed: Bool = false) async -> ProStore.PurchaseOutcome {
        await store.purchase(plan, confirmed: confirmed) { try await $0.purchase() }
    }

    private func transaction(_ plan: ProPlan) throws -> SKTestTransaction {
        try #require(session.allTransactions().filter { $0.productIdentifier == plan.productID }.max { $0.purchaseDate < $1.purchaseDate })
    }

    @Test(arguments: ProPlan.allCases) func everyPlanUnlocksAndIsFinished(_ plan: ProPlan) async throws {
        let store = try await store()
        #expect(store.membership == .free)
        #expect(await buy(plan, store) == .unlocked)
        #expect(store.membership.plan == plan && store.membership.isPro)
        #expect(store.notice == .unlocked(plan))
        #expect(MembershipSnapshot.read(location)?.allowsPro() == true)
        var unfinished = 0
        for await _ in StoreKit.Transaction.unfinished { unfinished += 1 }
        #expect(unfinished == 0)
        // Buying what one has isn't offered again.
        #expect(await buy(plan, store) == .notNeeded)
        #expect(session.allTransactions().count == 1)
        // A new launch reads it back without any stored flag.
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(try await self.store().membership.plan == plan)
    }

    @Test func lifetimeOwnersAreNotSoldSubscriptions() async throws {
        let store = try await store()
        #expect(await buy(.lifetime, store) == .unlocked)
        for plan in ProPlan.allCases { #expect(await buy(plan, store) == .notNeeded) }
    }

    @Test func aTapDuringAPurchaseDoesNothing() async throws {
        let store = try await store()
        async let first = buy(.yearly, store)
        await Task.yield()
        let second = await buy(.monthly, store)
        #expect(await first == .unlocked)
        #expect(second == .busy)
        #expect(session.allTransactions().count == 1)
    }

    @Test func cancelingAndFailingUnlockNothing() async throws {
        let store = try await store()
        #expect(await store.purchase(.yearly) { _ in .userCancelled } == .cancelled)
        #expect(store.notice == nil && store.activity == nil)
        // Thrown here: `setSimulatedError(nil)` doesn't always end the simulated failure on the iOS 26.2 simulator.
        #expect(await store.purchase(.yearly) { _ in throw StoreKitError.unknown } == .failed)
        #expect(store.notice == .purchaseFailed)
        #expect(store.membership == .free && MembershipSnapshot.read(location)?.allowsPro() != true)
        #expect(await buy(.yearly, store) == .unlocked)
    }

    @Test func unverifiedTransactionsAreRefused() async throws {
        let store = try await store()
        try await session.setSimulatedError(.verification(.invalidSignature), forAPI: .verification)
        #expect(await buy(.lifetime, store) == .failed)
        #expect(store.notice == .unverified && !store.membership.isPro)
        let fresh = ProStore(location: location)
        await fresh.reconcile()
        #expect(!fresh.membership.isPro)
        try await session.setSimulatedError(nil, forAPI: .verification)
    }

    @Test func askToBuyWaitsForApproval() async throws {
        session.askToBuyEnabled = true
        let store = try await store()
        #expect(await buy(.yearly, store) == .pending)
        #expect(store.notice == .pending && !store.membership.isPro)
        try session.approveAskToBuyTransaction(identifier: transaction(.yearly).identifier)
        try await until("approval") { store.membership.plan == .yearly && store.notice == .unlocked(.yearly) }
    }

    /// Paid while the app wasn't there to deliver it: the next launch does.
    @Test func anInterruptedPurchaseIsDeliveredLater() async throws {
        _ = try await session.buyProduct(identifier: ProPlan.lifetime.productID)
        let store = try await store()
        try await until("delivery") { store.membership.lifetime != nil }
        try await until("finish") {
            for await _ in StoreKit.Transaction.unfinished { return false }
            return true
        }
    }

    @Test func restoreTellsWhatItFound() async throws {
        let store = try await store()
        await store.restore(sync: {})
        #expect(store.notice == .nothingToRestore)
        await store.restore(sync: { throw StoreKitError.userCancelled })
        #expect(store.notice == nil)
        await store.restore(sync: { throw StoreKitError.networkError(URLError(.notConnectedToInternet)) })
        #expect(store.notice == .offline)
        await store.restore(sync: { throw StoreKitError.unknown })
        #expect(store.notice == .restoreFailed)
        _ = try await session.buyProduct(identifier: ProPlan.lifetime.productID)
        // `AppStore.sync` returns after the purchases are listed; this stand-in for it must wait for the same.
        await store.restore(sync: {
            try await self.until("the purchase") { await StoreKit.Transaction.currentEntitlement(for: ProPlan.lifetime.productID) != nil }
        })
        #expect(store.notice == .restored(.lifetime))
        #expect(store.activity == nil)
    }

    @Test func aCanceledRenewalKeepsAccessUntilItExpires() async throws {
        let store = try await store()
        #expect(await buy(.monthly, store) == .unlocked)
        try session.disableAutoRenewForTransaction(identifier: transaction(.monthly).identifier)
        try await until("cancellation") {
            await store.reconcile()
            return store.membership.subscription?.willRenew == false
        }
        #expect(store.membership.isPro)
        #expect(!store.isCurrent(.monthly))
        try session.expireSubscription(productIdentifier: ProPlan.monthly.productID)
        try await until("expiry") {
            await store.reconcile()
            return !store.membership.isPro
        }
        #expect(store.membership.isKnown && store.membership.lapsed?.plan == .monthly)
        #expect(MembershipSnapshot.read(location)?.allowsPro() == false)
    }

    @Test func renewalsContinueAccess() async throws {
        let store = try await store()
        #expect(await buy(.monthly, store) == .unlocked)
        let first = try #require(store.membership.subscription)
        try session.forceRenewalOfSubscription(productIdentifier: ProPlan.monthly.productID)
        try await until("renewal") {
            await store.reconcile()
            return store.membership.subscription.map { $0.transactionID != first.transactionID } == true
        }
        #expect(store.membership.isPro)
    }

    @Test func switchingPlansStaysInTheGroup() async throws {
        let store = try await store()
        #expect(await buy(.monthly, store) == .unlocked)
        // Equal levels with different periods change at the next renewal: Apple's rule.
        #expect(await buy(.yearly, store) == .unlocked)
        // The renewal information can arrive after the purchase returns.
        try await until("the new plan") {
            await store.reconcile()
            let right = store.membership.subscription
            return right?.plan == .yearly || right?.renewsTo == .yearly
        }
    }

    @Test func refundsAreIndependentAndKeepNothingStale() async throws {
        let store = try await store()
        #expect(await buy(.monthly, store) == .unlocked)
        #expect(await buy(.lifetime, store) == .needsConfirmation)
        #expect(session.allTransactions().count == 1)
        #expect(await buy(.lifetime, store, confirmed: true) == .unlocked)
        #expect(store.membership.lifetime != nil && store.membership.subscription?.plan == .monthly)
        try session.refundTransaction(identifier: transaction(.lifetime).identifier)
        try await until("lifetime refund") { store.membership.lifetime == nil }
        #expect(store.membership.plan == .monthly)
        try session.refundTransaction(identifier: transaction(.monthly).identifier)
        try await until("monthly refund") { !store.membership.isPro }
        #expect(store.membership.isKnown)
    }

    @Test func refundedSubscriptionFallsBackToLifetime() async throws {
        let store = try await store()
        #expect(await buy(.yearly, store) == .unlocked)
        #expect(await buy(.lifetime, store, confirmed: true) == .unlocked)
        try session.refundTransaction(identifier: transaction(.yearly).identifier)
        try await until("yearly refund") { store.membership.subscription == nil }
        #expect(store.membership.lifetime != nil)
    }

    @Test func billingRetryUsesOnlyTheVerifiedGracePeriod() async throws {
        session.billingGracePeriodIsEnabled = true
        session.shouldEnterBillingRetryOnRenewal = true
        let store = try await store()
        #expect(await buy(.monthly, store) == .unlocked)
        try? session.forceRenewalOfSubscription(productIdentifier: ProPlan.monthly.productID)
        try await until("retry") {
            await store.reconcile()
            return (store.membership.subscription ?? store.membership.lapsed)?.isInBillingRetry == true
        }
        let right = try #require(store.membership.subscription ?? store.membership.lapsed)
        #expect(store.membership.isPro == right.covers(.now))
        #expect(right.graceUntil != nil)
    }

    @Test func offlineKeepsTheMembershipAndSaysSo() async throws {
        let store = try await store()
        #expect(await buy(.lifetime, store) == .unlocked)
        // Thrown here: StoreKit answers from its cache whatever `setSimulatedError` says.
        await store.loadProducts { _ in throw StoreKitError.unknown }
        #expect(store.catalog == .unavailable && store.products.isEmpty)
        await store.loadProducts { _ in throw StoreKitError.systemError(URLError(.timedOut)) }
        #expect(store.catalog == .offline)
        await store.loadProducts { _ in throw StoreKitError.networkError(URLError(.notConnectedToInternet)) }
        #expect(store.catalog == .offline && store.products.isEmpty)
        #expect(store.membership.lifetime != nil)
        #expect(await buy(.monthly, store) == .failed)
        await store.refresh()
        #expect(store.catalog == .ready)
    }

    /// The price comes from the storefront; the app's language changes nothing.
    @Test(arguments: [("USA", "USD"), ("EGY", "EGP"), ("SAU", "SAR"), ("ARE", "AED"), ("GBR", "GBP"), ("DEU", "EUR"), ("FRA", "EUR")])
    func pricesFollowTheStorefront(_ country: String, _ currency: String) async throws {
        session.storefront = country
        for language in ["en_US", "ar_EG"] {
            session.locale = Locale(identifier: language)
            let store = try await store()
            #expect(store.storefront == nil || store.products.count == 3)
            for plan in ProPlan.allCases {
                let product = try #require(store.products[plan])
                #expect(ProRights.price(product).currency == currency, "\(country) \(language) \(plan)")
                #expect(!product.displayPrice.isEmpty)
            }
            #expect(store.yearlySavings == 37)
        }
    }

    /// What the fixtures measure is the arithmetic: 12 × 1.99 = 23.88, 14.99 → 37%.
    @Test func changingCountryReplacesThePrices() async throws {
        let store = try await store()
        let before = try #require(store.products[.yearly]?.displayPrice)
        session.storefront = "EGY"
        await store.loadProducts()
        try await until("Egyptian prices") { store.products[.yearly].map { $0.displayPrice != before } == true }
        #expect(store.products[.yearly].map(ProRights.price)?.currency == "EGP")
    }

    /// Closing Apple's code sheet is not proof of anything.
    @Test func dismissingTheCodeSheetUnlocksNothing() async throws {
        let store = try await store()
        store.beginRedeeming()
        await store.finishRedeeming(.success(()))
        #expect(store.notice == .redeemUnconfirmed && !store.membership.isPro)
        store.beginRedeeming()
        await store.finishRedeeming(.failure(StoreKitError.userCancelled))
        #expect(store.notice == nil)
        store.beginRedeeming()
        await store.finishRedeeming(.failure(StoreKitError.unknown))
        #expect(store.notice == .redeemFailed)
        // The verified transaction is: here, one that arrives while the sheet was open.
        store.beginRedeeming()
        _ = try await session.buyProduct(identifier: ProPlan.lifetime.productID)
        await store.finishRedeeming(.success(()))
        try await until("gift") { store.notice == .gift(.lifetime) }
        #expect(store.membership.lifetime != nil)
    }
}
