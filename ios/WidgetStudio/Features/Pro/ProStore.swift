import Observation
import StoreKit
import SwiftUI
import WidgetKitCore

/// StoreKit 2 for Widget Studio PRO (ADR-048): products, purchases and the one membership every screen reads.
/// Access comes only from transactions StoreKit verified on this device; nothing else in the app can set it.
@MainActor
@Observable
final class ProStore {
    enum Catalog: Equatable { case loading, ready, offline, unavailable }

    /// What is running now. One at a time, so a double tap can't buy twice.
    enum Activity: Equatable { case buying(ProPlan), restoring }

    enum Notice: Equatable, Identifiable {
        case unlocked(ProPlan)
        case gift(ProPlan)
        case pending
        case restored(ProPlan)
        case nothingToRestore
        case restoreFailed
        case purchaseFailed
        case offline
        case notAllowed
        case unverified
        case redeemUnconfirmed
        case redeemFailed

        var id: String { "\(self)" }
        var isSuccess: Bool {
            switch self {
            case .unlocked, .gift, .restored: true
            default: false
            }
        }
    }

    enum PurchaseOutcome: Equatable { case unlocked, pending, cancelled, failed, needsConfirmation, notNeeded, busy }

    private(set) var catalog: Catalog = .loading
    private(set) var products: [ProPlan: Product] = [:]
    /// The App Store country the products belong to.
    private(set) var storefront: String?
    private(set) var activity: Activity?
    var notice: Notice?

    private var verified: Membership = .unknown
    @ObservationIgnored private let location: StoreLocation
    @ObservationIgnored private var listeners: [Task<Void, Never>] = []
    @ObservationIgnored private var reconciling: Task<Void, Never>?
    @ObservationIgnored private var wantsAnotherPass = false
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var expiryTimer: Task<Void, Never>?
    /// Rights delivered by StoreKit in this run, until `currentEntitlements` lists them too.
    @ObservationIgnored private var delivered: [UInt64: ProRight] = [:]
    /// Set while Apple's redemption sheet is open and shortly after.
    @ObservationIgnored private var redeemingSince: Date?

    /// `isLive: false` makes no StoreKit call (previews and tests of screens).
    init(location: StoreLocation = AppGroupResolver.resolve(), isLive: Bool = true) {
        self.location = location
        #if DEBUG
        if let fixed = Self.testMembership {
            verified = fixed
            catalog = .unavailable
            if !Self.testUsesStore { return }
        }
        #endif
        guard isLive else { return }
        listen()
        Task {
            await reconcile()
            await loadProducts()
        }
    }

    deinit { listeners.forEach { $0.cancel() } }

    // MARK: What the user has

    /// The membership now; temporary rights end at their verified time even offline.
    var membership: Membership { verified.current() }

    func access(activeDesigns: Int) -> FeatureAccess { FeatureAccess(membership: membership, activeDesigns: activeDesigns, terms: RemoteModel.shared.controls.terms) }

    /// Waits for StoreKit's first answer, so a member never sees a paywall flash.
    func ready() async {
        if !verified.isKnown { await reconcile() }
    }

    private func listen() {
        // One listener for the life of the app: renewals, refunds, Ask to Buy approvals, codes redeemed in the App Store.
        listeners.append(Task { [weak self] in
            for await result in StoreKit.Transaction.updates { await self?.handle(result, isUpdate: true) }
        })
        listeners.append(Task { [weak self] in
            // Canceling, or choosing another plan for the next renewal, makes no transaction: only the status changes.
            for await _ in Product.SubscriptionInfo.Status.updates { await self?.reconcile() }
        })
        listeners.append(Task { [weak self] in
            for await _ in Storefront.updates { await self?.storefrontChanged() }
        })
        listeners.append(Task { [weak self] in
            // What was paid for while the app was closed or interrupted.
            for await result in StoreKit.Transaction.unfinished { await self?.handle(result, isUpdate: false) }
        })
    }

    /// Delivers a verified transaction, then finishes it. An unverified one gives nothing and stays unfinished.
    @discardableResult
    private func handle(_ result: VerificationResult<StoreKit.Transaction>, isUpdate: Bool, isPurchase: Bool = false) async -> Bool {
        guard case .verified(let transaction) = result, let right = ProRights.right(transaction) else { return false }
        let before = membership
        delivered[transaction.id] = right
        await reconcile()
        await transaction.finish()
        // An approval may already be in the membership (a refresh read it first); "waiting" must still end.
        let isNew = right.covers(.now) && (!before.covers(right.plan) || notice == .pending)
        if isNew, !isPurchase, activity != .restoring, notice != .restored(right.plan) {
            let isGift = right.isOffer || isRedeeming
            notice = isGift ? .gift(right.plan) : .unlocked(right.plan)
            redeemingSince = nil
        }
        return right.covers(.now)
    }

    // MARK: Reconciliation

    /// Reads every verified entitlement again. Runs one at a time; a call during a pass gets a fresh one after it, so
    /// an older answer never overwrites a newer one.
    func reconcile() async {
        #if DEBUG
        if Self.testMembership != nil, !Self.testUsesStore { return }
        #endif
        wantsAnotherPass = true
        if let reconciling { return await reconciling.value }
        let work = Task {
            while wantsAnotherPass {
                wantsAnotherPass = false
                var rights = await ProRights.current()
                for (id, right) in delivered {
                    if let index = rights.firstIndex(where: { $0.transactionID == id }) {
                        // A refund that arrived as an update wins over an older listing.
                        if right.revoked != nil { rights[index].revoked = right.revoked }
                    } else if !rights.contains(where: { $0.plan.isRecurring && right.plan.isRecurring && $0.purchased >= right.purchased }) {
                        rights.append(right)
                    }
                }
                apply(Membership.resolve(rights))
            }
            reconciling = nil
        }
        reconciling = work
        await work.value
    }

    private func apply(_ membership: Membership) {
        if verified != membership { verified = membership }
        if (try? MembershipSnapshot(membership).write(location)) == true { AppReloads.all("membership") }
        expiryTimer?.cancel()
        guard let end = membership.validUntil else { return }
        expiryTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(min(max(end.timeIntervalSinceNow + 1, 1), 86_400)))
            if !Task.isCancelled { await self?.reconcile() }
        }
    }

    /// Back in the foreground: the membership, and the prices of the storefront the user has now.
    func refresh() async {
        #if DEBUG
        // Fixed UI-test memberships must not contact StoreKit for prices or storefronts.
        if Self.testMembership != nil, !Self.testUsesStore { return }
        #endif
        await reconcile()
        if products.count < ProPlan.allCases.count || catalog != .ready {
            await loadProducts()
        } else if await Storefront.current?.id != storefront {
            await loadProducts()
        }
    }

    // MARK: Products

    private func storefrontChanged() async {
        // Prices of the old country must not stay on screen.
        products = [:]
        await loadProducts()
        await reconcile()
    }

    func loadProducts(using fetch: ([String]) async throws -> [Product] = { try await Product.products(for: $0) }) async {
        loadGeneration += 1
        let generation = loadGeneration
        if products.isEmpty { catalog = .loading }
        let country = await Storefront.current?.id
        let found: [Product]
        do {
            found = try await fetch(ProPlan.allCases.map(\.productID))
        } catch {
            guard generation == loadGeneration else { return }
            products = [:]
            catalog = ProRights.isOffline(error) ? .offline : .unavailable
            return
        }
        // A slower answer for a country the user has left is dropped.
        let now = await Storefront.current?.id
        guard generation == loadGeneration else { return }
        guard now == country else { return await loadProducts(using: fetch) }
        var list: [ProPlan: Product] = [:]
        for product in found {
            if let plan = ProPlan(productID: product.id), ProRights.matches(product, plan) { list[plan] = product }
        }
        products = list
        storefront = country
        catalog = list.isEmpty ? .unavailable : .ready
    }

    /// How much the yearly plan really saves against twelve months, from the store's regular prices.
    var yearlySavings: Int? {
        ProSavings.percent(monthly: products[.monthly].map(ProRights.price), yearly: products[.yearly].map(ProRights.price))
    }

    // MARK: Buying

    /// A plan the user already has and that will go on: nothing to buy.
    func isCurrent(_ plan: ProPlan) -> Bool {
        let membership = membership
        if membership.lifetime != nil { return true }
        guard let subscription = membership.subscription, plan == subscription.plan else { return false }
        return subscription.willRenew != false
    }

    /// Buys `plan`. `action` is SwiftUI's purchase action, so Apple's sheet opens over the right window.
    /// Buying lifetime with a running subscription needs `confirmed`: Apple keeps charging it until it is canceled.
    func purchase(_ plan: ProPlan, confirmed: Bool = false, using action: @MainActor (Product) async throws -> Product.PurchaseResult) async -> PurchaseOutcome {
        guard activity == nil else { return .busy }
        guard let product = products[plan] else { return .failed }
        activity = .buying(plan)
        defer { activity = nil }
        await reconcile()
        guard !isCurrent(plan) else { return .notNeeded }
        if plan == .lifetime, membership.subscription != nil, !confirmed { return .needsConfirmation }
        notice = nil
        do {
            switch try await action(product) {
            case .success(let result):
                guard await handle(result, isUpdate: false, isPurchase: true) else {
                    notice = .unverified
                    return .failed
                }
                notice = .unlocked(plan)
                return .unlocked
            case .pending:
                notice = .pending
                return .pending
            case .userCancelled:
                return .cancelled
            @unknown default:
                return .cancelled
            }
        } catch {
            if case StoreKitError.userCancelled = error { return .cancelled }
            notice = ProRights.isOffline(error) ? .offline : ProRights.isNotAllowed(error) ? .notAllowed : .purchaseFailed
            return .failed
        }
    }

    /// Restore Purchases: only on the user's tap, because Apple may ask them to sign in.
    func restore(sync: () async throws -> Void = { try await AppStore.sync() }) async {
        guard activity == nil else { return }
        activity = .restoring
        defer { activity = nil }
        notice = nil
        do {
            try await sync()
        } catch {
            if case StoreKitError.userCancelled = error { return }
            // The App Store couldn't be reached; what is on this device still counts.
            await reconcile()
            notice = membership.plan.map(Notice.restored) ?? (ProRights.isOffline(error) ? .offline : .restoreFailed)
            return
        }
        await reconcile()
        notice = membership.plan.map(Notice.restored) ?? .nothingToRestore
    }

    // MARK: Gift codes

    private var isRedeeming: Bool { redeemingSince.map { Date.now.timeIntervalSince($0) < 600 } ?? false }

    func beginRedeeming() {
        notice = nil
        redeemingSince = .now
    }

    /// Apple's sheet closed. That proves nothing by itself: only a verified transaction does.
    func finishRedeeming(_ result: Result<Void, Error>) async {
        let before = membership
        if case .failure(let error) = result {
            if case StoreKitError.userCancelled = error { redeemingSince = nil } else { notice = .redeemFailed }
            return
        }
        for _ in 0..<4 {
            await reconcile()
            if notice?.isSuccess == true { return }
            if let plan = membership.plan, !before.covers(plan) {
                notice = .gift(plan)
                redeemingSince = nil
                return
            }
            try? await Task.sleep(for: .milliseconds(700))
        }
        if notice == nil { notice = .redeemUnconfirmed }
    }
}

extension Membership {
    func covers(_ plan: ProPlan) -> Bool { plan == .lifetime ? lifetime != nil : subscription?.plan == plan }
}

#if DEBUG
/// Debug builds only: UI tests and screenshots of each membership. Release builds don't contain this code.
extension ProStore {
    private static var arguments: [String] { ProcessInfo.processInfo.arguments }

    /// `-uiTestingMembership free|monthly|yearly|lifetime|both|expired`.
    static var testMembership: Membership? {
        guard arguments.contains("-uiTesting"), let index = arguments.firstIndex(of: "-uiTestingMembership"), index + 1 < arguments.count else { return nil }
        let month = ProRight(plan: .monthly, transactionID: 1, purchased: .now.addingTimeInterval(-864_000), expires: .now.addingTimeInterval(1_728_000), willRenew: true)
        let year = ProRight(plan: .yearly, transactionID: 2, purchased: .now.addingTimeInterval(-864_000), expires: .now.addingTimeInterval(30_672_000), willRenew: true)
        let lifetime = ProRight(plan: .lifetime, transactionID: 3, purchased: .now.addingTimeInterval(-864_000))
        var expired = month
        expired.expires = .now.addingTimeInterval(-86_400)
        let rights: [String: [ProRight]] = ["monthly": [month], "yearly": [year], "lifetime": [lifetime], "both": [month, lifetime], "expired": [expired]]
        return .resolve(rights[arguments[index + 1]] ?? [])
    }

    static var testUsesStore: Bool { arguments.contains("-uiTestingStoreKit") }
}
#endif
