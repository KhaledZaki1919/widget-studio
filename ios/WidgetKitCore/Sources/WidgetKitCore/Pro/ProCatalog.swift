import Foundation

/// The three ways to own Widget Studio PRO (ADR-048). Every plan unlocks the same local features in every
/// storefront. Prices never live here: the app shows only what StoreKit returns.
public enum ProPlan: String, Codable, Sendable, CaseIterable, Identifiable {
    case monthly, yearly, lifetime

    public var id: String { rawValue }
    public var productID: String { "com.khaled.widgetstudio.pro.\(rawValue)" }
    public var isRecurring: Bool { self != .lifetime }

    public init?(productID: String) {
        guard let plan = Self.allCases.first(where: { $0.productID == productID }) else { return nil }
        self = plan
    }

    /// Whether a store product is what this plan promises. A product configured with another type or period is
    /// treated as unavailable instead of being sold under the wrong label.
    public func matches(isSubscription: Bool, isNonConsumable: Bool, months: Int?) -> Bool {
        switch self {
        case .monthly: isSubscription && months == 1
        case .yearly: isSubscription && months == 12
        case .lifetime: isNonConsumable
        }
    }
}

/// What the store returned about one recurring plan, for comparing the two.
public struct ComparablePrice: Sendable, Equatable {
    public let amount: Decimal
    public let currency: String
    /// Subscriptions compare only inside one group, at one level of service.
    public let group: String?

    public init(amount: Decimal, currency: String, group: String?) {
        self.amount = amount
        self.currency = currency
        self.group = group
    }
}

public enum ProSavings {
    /// floor(100 × (12 × monthly − yearly) ÷ (12 × monthly)) of the regular prices; nil when the two can't be
    /// compared honestly or there is nothing to save.
    public static func percent(monthly: ComparablePrice?, yearly: ComparablePrice?) -> Int? {
        guard let monthly, let yearly, monthly.currency == yearly.currency, let group = monthly.group, group == yearly.group,
              monthly.amount > 0, yearly.amount > 0 else { return nil }
        let year = monthly.amount * 12
        var share = (year - yearly.amount) * 100 / year
        var floored = Decimal()
        NSDecimalRound(&floored, &share, 0, .down)
        let percent = NSDecimalNumber(decimal: floored).intValue
        return percent > 0 ? percent : nil
    }
}
