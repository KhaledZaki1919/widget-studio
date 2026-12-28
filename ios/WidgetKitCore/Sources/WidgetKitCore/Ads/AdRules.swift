import Foundation

public enum AdFormat: String, Sendable, CaseIterable { case native, rewarded, interstitial }

/// Which ads a build may ask for (ADR-054). Real ads belong only to the copy installed from the App Store: showing or
/// tapping them while developing or testing is invalid traffic for AdMob.
public enum AdInventory: String, Sendable, Equatable {
    case off, test, production

    /// - Parameters:
    ///   - isStoreBuild: compiled with `WS_APPSTORE`, in Release, with the app's own bundle ID.
    ///   - isFromAppStore: Apple's signed word about this install; nil when it couldn't be verified.
    public static func resolve(isStoreBuild: Bool, isFromAppStore: Bool?) -> AdInventory {
        guard isStoreBuild else { return .test }
        // TestFlight and App Review run the same build; not knowing means no ads at all.
        guard let isFromAppStore else { return .off }
        return isFromAppStore ? .production : .test
    }

    public func unit(_ format: AdFormat) -> String? {
        switch (self, format) {
        case (.off, _): nil
        // Google's own test units.
        case (.test, .native): "ca-app-pub-3940256099942544/3986624511"
        case (.test, .rewarded): "ca-app-pub-3940256099942544/1712485313"
        case (.test, .interstitial): "ca-app-pub-3940256099942544/4411468910"
        case (.production, .native): "ca-app-pub-4121949232531243/6240314448"
        case (.production, .rewarded): "ca-app-pub-4121949232531243/9963937036"
        case (.production, .interstitial): "ca-app-pub-4121949232531243/2085447011"
        }
    }
}

public enum AdPlacement {
    /// After which groups (rows of the gallery, by their number of templates) an ad goes: one per `interval` templates,
    /// never before the first or after the last, at most `limit`.
    public static func breaks(groups: [Int], interval: Int, limit: Int) -> [Int] {
        guard interval > 0, limit > 0 else { return [] }
        var (result, seen): ([Int], Int) = ([], 0)
        for (index, count) in groups.enumerated().dropLast() {
            seen += count
            guard seen >= interval else { continue }
            result.append(index)
            seen = 0
            if result.count == limit { break }
        }
        return result
    }
}

/// What was shown and tried since the user came to the app. A long time away starts a new session.
public struct AdSession: Sendable, Equatable {
    /// Away for this long, the next return is a new session.
    public static let restart: TimeInterval = 30 * 60
    /// Nothing covers the screen this soon after opening the app.
    public static let quietStart: TimeInterval = 60
    /// Failed requests: at most this many per session and format, this far apart.
    public static let mostFailures = 2
    public static let retryAfter: TimeInterval = 60

    public private(set) var started: Date
    public private(set) var natives = 0
    public private(set) var interstitials = 0
    private var failures: [AdFormat: Int] = [:]
    private var lastFailure: [AdFormat: Date] = [:]
    private var left: Date?

    public init(started: Date = .now) { self.started = started }

    public mutating func leave(at now: Date = .now) { left = left ?? now }

    /// True when this return starts a new session.
    @discardableResult
    public mutating func come(at now: Date = .now) -> Bool {
        defer { left = nil }
        guard let left, now.timeIntervalSince(left) >= Self.restart else { return false }
        self = AdSession(started: now)
        return true
    }

    public func mayRequest(_ format: AdFormat, at now: Date = .now) -> Bool {
        guard failures[format, default: 0] < Self.mostFailures else { return false }
        return lastFailure[format].map { abs(now.timeIntervalSince($0)) >= Self.retryAfter } ?? true
    }

    public mutating func failed(_ format: AdFormat, at now: Date = .now) {
        failures[format, default: 0] += 1
        lastFailure[format] = now
    }

    public func mayLoadNative(_ ads: RemoteConfiguration.Ads, at now: Date = .now) -> Bool {
        ads.native && natives < ads.nativeMaxPerSession && mayRequest(.native, at: now)
    }

    public mutating func loadedNative() { natives += 1 }

    /// `lastFullScreen`: the last ad that covered the screen, in this session or an earlier one.
    public func mayShowInterstitial(_ ads: RemoteConfiguration.Ads, lastFullScreen: Date?, at now: Date = .now) -> Bool {
        guard ads.interstitial, interstitials < ads.interstitialMaxPerSession, now.timeIntervalSince(started) >= Self.quietStart else { return false }
        // A clock set back must not open the gate, so the distance counts in both directions.
        return lastFullScreen.map { abs(now.timeIntervalSince($0)) >= Double(ads.interstitialCooldownSeconds) } ?? true
    }

    public mutating func showedInterstitial() { interstitials += 1 }
}

/// Pro templates opened for a while by rewarded ads (ADR-054). It never says anything about Pro: a member's rights come
/// only from StoreKit, and an entry here only lets one template be customized and saved until it ends.
public struct RewardLedger: Codable, Sendable, Equatable {
    /// One ad the user chose to watch, named before it is shown.
    public struct Claim: Codable, Sendable, Equatable {
        public let id: String
        public let templateID: String
        public let hours: Int
        /// When the SDK said the reward was earned.
        public var earned: Date?

        public init(id: String = UUID().uuidString, templateID: String, hours: Int) {
            self.id = id
            self.templateID = templateID
            self.hours = min(max(hours, 1), 168)
        }
    }

    public struct Unlock: Codable, Sendable, Equatable {
        public let from: Date
        public let until: Date
    }

    static let kept = 200
    /// Google's callback normally takes seconds; after a day it isn't coming.
    static let patience: TimeInterval = 86_400

    private(set) var unlocks: [String: Unlock] = [:]
    private(set) var used: [String] = []
    /// Earned, waiting for the server to confirm.
    public private(set) var pending: [Claim] = []

    public init() {}

    /// The end of a template's open time, or nil when it isn't open. A clock set back closes it.
    public func openUntil(_ templateID: String, at now: Date = .now) -> Date? {
        guard let unlock = unlocks[templateID], unlock.from.addingTimeInterval(-300) <= now, now < unlock.until else { return nil }
        return unlock.until
    }

    /// Opens the claim's template. False when this ad was already counted.
    @discardableResult
    public mutating func grant(_ claim: Claim, at now: Date = .now) -> Bool {
        pending.removeAll { $0.id == claim.id }
        guard claim.earned != nil, !used.contains(claim.id) else { return false }
        used = Array((used + [claim.id]).suffix(Self.kept))
        let until = now.addingTimeInterval(Double(claim.hours) * 3600)
        // A second ad never shortens what is open.
        unlocks[claim.templateID] = Unlock(from: now, until: max(until, openUntil(claim.templateID, at: now) ?? until))
        return true
    }

    public mutating func wait(for claim: Claim) {
        guard claim.earned != nil, !used.contains(claim.id), !pending.contains(where: { $0.id == claim.id }) else { return }
        pending.append(claim)
    }

    /// Forgets what ended.
    public mutating func clean(at now: Date = .now) {
        unlocks = unlocks.filter { now < $0.value.until }
        pending.removeAll { claim in claim.earned.map { abs(now.timeIntervalSince($0)) > Self.patience } ?? true }
    }

    // MARK: Storage

    static let fileName = "ad-rewards"

    public static func read(_ cache: DataCache = DataCache()) -> RewardLedger { cache.read(RewardLedger.self, fileName) ?? RewardLedger() }
    public func write(_ cache: DataCache = DataCache()) throws { try cache.write(self, Self.fileName) }

    /// Whether the server's document confirms `claim`.
    public static func confirms(_ document: Data, _ claim: Claim) -> Bool {
        struct Answer: Decodable { let claim: String }
        return (try? JSONDecoder().decode(Answer.self, from: document))?.claim == claim.id
    }
}
