import Foundation

/// One purchase as StoreKit verified it. The app builds these only from verified transactions (`ProStore`);
/// nothing in a design, file, link, QR code or backup can make one.
public struct ProRight: Sendable, Equatable {
    public let plan: ProPlan
    public let transactionID: UInt64
    public let purchased: Date
    public var expires: Date?
    public var revoked: Date?
    /// Verified end of Apple's billing grace period.
    public var graceUntil: Date?
    /// Replaced by a higher level of the same group.
    public var isUpgraded: Bool
    /// From verified renewal information; nil when it isn't known.
    public var willRenew: Bool?
    public var renewsTo: ProPlan?
    /// Apple is retrying a failed payment. By itself it never extends access.
    public var isInBillingRetry: Bool
    /// Bought with an Apple offer code or another offer.
    public var isOffer: Bool

    public init(plan: ProPlan, transactionID: UInt64 = 0, purchased: Date, expires: Date? = nil, revoked: Date? = nil,
                graceUntil: Date? = nil, isUpgraded: Bool = false, willRenew: Bool? = nil, renewsTo: ProPlan? = nil,
                isInBillingRetry: Bool = false, isOffer: Bool = false) {
        self.plan = plan
        self.transactionID = transactionID
        self.purchased = purchased
        self.expires = expires
        self.revoked = revoked
        self.graceUntil = graceUntil
        self.isUpgraded = isUpgraded
        self.willRenew = willRenew
        self.renewsTo = renewsTo
        self.isInBillingRetry = isInBillingRetry
        self.isOffer = isOffer
    }

    /// End of verified coverage; nil for lifetime. A subscription without an expiry covers nothing.
    public var coveredUntil: Date? {
        guard plan.isRecurring else { return nil }
        guard let expires else { return .distantPast }
        return max(expires, graceUntil ?? expires)
    }

    public func covers(_ now: Date) -> Bool {
        guard revoked == nil, !isUpgraded else { return false }
        guard let coveredUntil else { return true }
        return coveredUntil > now
    }

    public func isInGrace(_ now: Date) -> Bool {
        guard covers(now), let expires else { return false }
        return expires <= now
    }
}

/// What the user owns now. Each right stands on its own: losing one falls back to the other.
public struct Membership: Sendable, Equatable {
    /// False until StoreKit has answered once: not the same as Free, so nothing is taken away or sold meanwhile.
    public var isKnown: Bool
    public var lifetime: ProRight?
    public var subscription: ProRight?
    /// The last subscription, when it no longer covers (its dates are still shown).
    public var lapsed: ProRight?

    public static let unknown = Membership(isKnown: false)
    public static let free = Membership(isKnown: true)

    public init(isKnown: Bool, lifetime: ProRight? = nil, subscription: ProRight? = nil, lapsed: ProRight? = nil) {
        self.isKnown = isKnown
        self.lifetime = lifetime
        self.subscription = subscription
        self.lapsed = lapsed
    }

    public var isPro: Bool { lifetime != nil || subscription != nil }
    /// Lifetime comes first when both exist.
    public var plan: ProPlan? { lifetime?.plan ?? subscription?.plan }
    /// When verified coverage ends; nil for lifetime and for Free.
    public var validUntil: Date? { lifetime == nil ? subscription?.coveredUntil : nil }

    public static func resolve(_ rights: [ProRight], now: Date = .now) -> Membership {
        let valid = rights.filter { $0.covers(now) }
        let recurring = valid.filter(\.plan.isRecurring).max { ($0.coveredUntil ?? .distantPast) < ($1.coveredUntil ?? .distantPast) }
        let lapsed = recurring == nil ? rights.filter { $0.plan.isRecurring && !$0.isUpgraded }.max { $0.purchased < $1.purchased } : nil
        return Membership(isKnown: true, lifetime: valid.first { $0.plan == .lifetime }, subscription: recurring, lapsed: lapsed)
    }

    /// The same facts at a later time, without asking StoreKit: temporary rights end when their verified time does.
    public func current(at now: Date = .now) -> Membership {
        guard isKnown, let subscription, !subscription.covers(now) else { return self }
        return Membership(isKnown: true, lifetime: lifetime, lapsed: subscription)
    }
}

/// The derived state shared with the widget extension: advisory only. It decides what Edit Widget lists; every save,
/// purchase and premium edit is checked against StoreKit in the app, and placed widgets always draw.
public struct MembershipSnapshot: Codable, Sendable, Equatable {
    public static let currentVersion = 1
    /// Older than this, it says nothing.
    public static let maxAge: TimeInterval = 45 * 86_400

    public var version: Int
    public var isPro: Bool
    public var written: Date
    public var validUntil: Date?

    public init(_ membership: Membership, now: Date = .now) {
        version = Self.currentVersion
        isPro = membership.isPro
        written = now
        validUntil = membership.validUntil
    }

    public func allowsPro(now: Date = .now) -> Bool {
        guard version == Self.currentVersion, isPro, written <= now.addingTimeInterval(300), now.timeIntervalSince(written) < Self.maxAge else { return false }
        return validUntil.map { $0 > now } ?? true
    }

    static func url(_ location: StoreLocation) -> URL { location.directory.appendingPathComponent("Pro/membership.json") }

    public static func read(_ location: StoreLocation = AppGroupResolver.resolve()) -> MembershipSnapshot? {
        guard let data = try? Data(contentsOf: url(location)), data.count < 4_096 else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(MembershipSnapshot.self, from: data)
    }

    /// Writes atomically; true when what widgets may offer changed.
    @discardableResult
    public func write(_ location: StoreLocation = AppGroupResolver.resolve()) throws -> Bool {
        let old = Self.read(location)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try FileProtection.write(try encoder.encode(self), to: Self.url(location))
        return old?.isPro != isPro
    }
}
