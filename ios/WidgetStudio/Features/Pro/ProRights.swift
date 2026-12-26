import Foundation
import StoreKit
import WidgetKitCore

/// Turns StoreKit's verified values into the app's own (ADR-048).
enum ProRights {
    /// A verified transaction of a known product with the type the plan promises; anything else is nothing.
    static func right(_ transaction: StoreKit.Transaction) -> ProRight? {
        guard let plan = ProPlan(productID: transaction.productID),
              transaction.productType == (plan.isRecurring ? .autoRenewable : .nonConsumable) else { return nil }
        return ProRight(plan: plan, transactionID: transaction.id, purchased: transaction.purchaseDate, expires: transaction.expirationDate,
                        revoked: transaction.revocationDate, isUpgraded: transaction.isUpgraded, isOffer: isOffer(transaction))
    }

    private static func isOffer(_ transaction: StoreKit.Transaction) -> Bool {
        if #available(iOS 17.2, *) { return transaction.offer?.type == .code }
        return transaction.offerType == .code
    }

    /// Every right StoreKit has verified on this device, the last lapsed subscription included.
    static func current() async -> [ProRight] {
        var rights: [UInt64: ProRight] = [:]
        var groups = Set<String>()
        func add(_ result: VerificationResult<StoreKit.Transaction>) {
            guard case .verified(let transaction) = result, let right = right(transaction) else { return }
            rights[transaction.id] = right
            if let group = transaction.subscriptionGroupID { groups.insert(group) }
        }
        for await result in StoreKit.Transaction.currentEntitlements { add(result) }
        for plan in ProPlan.allCases where plan.isRecurring {
            if let result = await StoreKit.Transaction.latest(for: plan.productID) { add(result) }
        }
        for group in groups {
            for status in (try? await Product.SubscriptionInfo.status(for: group)) ?? [] {
                guard case .verified(let transaction) = status.transaction, case .verified(let renewal) = status.renewalInfo,
                      var right = rights[transaction.id] ?? right(transaction) else { continue }
                right.willRenew = renewal.willAutoRenew
                right.renewsTo = renewal.autoRenewPreference.flatMap(ProPlan.init(productID:))
                right.isInBillingRetry = renewal.isInBillingRetry
                right.graceUntil = renewal.gracePeriodExpirationDate
                rights[transaction.id] = right
            }
        }
        return rights.values.sorted { $0.transactionID < $1.transactionID }
    }

    static func matches(_ product: Product, _ plan: ProPlan) -> Bool {
        let period = product.subscription?.subscriptionPeriod
        let months: Int? = switch period?.unit {
        case .month: period?.value
        case .year: period.map { $0.value * 12 }
        default: nil
        }
        return plan.matches(isSubscription: product.type == .autoRenewable, isNonConsumable: product.type == .nonConsumable, months: months)
    }

    static func price(_ product: Product) -> ComparablePrice {
        ComparablePrice(amount: product.price, currency: product.priceFormatStyle.currencyCode, group: product.subscription?.subscriptionGroupID)
    }

    /// A twelfth of the yearly price in the store's own currency format.
    static func monthlyEquivalent(_ product: Product) -> String { (product.price / 12).formatted(product.priceFormatStyle) }

    static func isOffline(_ error: Error) -> Bool {
        if case StoreKitError.networkError = error { return true }
        // StoreKit often wraps the connection error in its own.
        if case StoreKitError.systemError(let inner) = error { return isOffline(inner) }
        if error is URLError || (error as NSError).domain == NSURLErrorDomain { return true }
        return ((error as NSError).userInfo[NSUnderlyingErrorKey] as? Error).map(isOffline) ?? false
    }

    static func isNotAllowed(_ error: Error) -> Bool {
        if case .purchaseNotAllowed = error as? Product.PurchaseError { return true }
        return false
    }
}
