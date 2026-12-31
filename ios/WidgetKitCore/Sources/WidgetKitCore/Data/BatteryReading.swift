import Foundation

/// One measurement of this device's battery (ADR-016, ADR-042, ADR-068): the level and the charger of the same moment, and
/// when that was. Nothing here is guessed: what iOS doesn't say stays nil and shows as unknown.
public struct BatteryReading: Codable, Equatable, Sendable {
    /// What iOS tells about the charger. `notCharging` (plugged in, held back by the phone) is Android's; iOS reports it as
    /// `charging`.
    public enum State: String, Codable, Sendable, CaseIterable { case unplugged, charging, full, notCharging }

    public let level: Double
    public let state: State?
    /// When the device itself was read: orders readings and expires the cache.
    public let measured: Date
    /// When the precise level this reading borrows was sent (ADR-047); nil for the device's own level.
    public var sampled: Date?
    /// The level the Shortcuts app gave (1% steps). `UIDevice` rounds to the closest 5% since iOS 17 (ADR-042).
    public var exact: Bool?

    enum CodingKeys: String, CodingKey { case level, state, charging, measured, sampled, exact }

    public init?(level: Double, state: State?, measured: Date, exact: Bool? = nil, sampled: Date? = nil) {
        guard (0...1).contains(level) else { return nil }
        self.level = level
        self.state = state
        self.measured = measured
        self.exact = exact
        self.sampled = sampled
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        level = try values.decode(Double.self, forKey: .level)
        // Before ADR-068 there was only "charging", which was also said of a full battery.
        let old = try values.decodeIfPresent(Bool.self, forKey: .charging).map { $0 ? State.charging : .unplugged }
        state = (try? values.decodeIfPresent(State.self, forKey: .state)) ?? old
        measured = try values.decode(Date.self, forKey: .measured)
        sampled = try values.decodeIfPresent(Date.self, forKey: .sampled)
        exact = try values.decodeIfPresent(Bool.self, forKey: .exact)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(level, forKey: .level)
        try values.encodeIfPresent(state, forKey: .state)
        try values.encode(measured, forKey: .measured)
        try values.encodeIfPresent(sampled, forKey: .sampled)
        try values.encodeIfPresent(exact, forKey: .exact)
    }

    /// The level is going up. A full battery isn't charging, it is only plugged in; nil when iOS didn't say.
    public var isCharging: Bool? { state.map { $0 == .charging } }
    public var isPlugged: Bool? { state.map { $0 != .unplugged } }

    /// Whether the cache may stand in for a reading iOS refused.
    public func usable(at now: Date) -> Bool {
        (0...1).contains(level) && (0..<900).contains(now.timeIntervalSince(measured))
            && (sampled.map { (0..<Self.exactLifetime).contains(now.timeIntervalSince($0)) } ?? true)
    }

    /// The age of the number shown: a later rounded reading never makes a precise one look newer.
    public var levelMeasured: Date { sampled ?? measured }

    /// After this the number is shown as old (`battery.isStale`): two of the reloads a battery widget asks for were missed.
    public static let staleAfter: TimeInterval = 1800
    public func isStale(at now: Date) -> Bool { !(0..<Self.staleAfter).contains(now.timeIntervalSince(measured)) }

    /// How long a precise level may refine the device's rounded one at all.
    public static let exactLifetime: TimeInterval = 7200
    /// How long it counts as the level now, whichever way the battery is going.
    static let exactFresh: TimeInterval = 900

    public static let cacheName = "battery-v1"
    /// The last level sent by the user's Shortcuts automation.
    public static let exactCacheName = "battery-exact-v1"
    /// Apple: "rounded to the closest multiple of 0.05", so the true level is at most half a step away.
    static let halfStep = 0.025

    /// A level as Shortcuts sends it: `87` or a share (`0.87`); 1 means 1%.
    public static func exact(shortcut value: Double, state: State?, measured: Date) -> BatteryReading? {
        guard value.isFinite, value >= 0, value <= 100 else { return nil }
        return BatteryReading(level: value < 1 ? value : value / 100, state: state, measured: measured, exact: true)
    }

    /// The device's rounded reading, or the precise one while it can still be the better of the two. It must round to what
    /// the device says now, with the charger as it was. For a quarter of an hour it then is the level. Later only while the
    /// battery can't have passed it: on battery the true level is at or under it, so it stays better than a rounded number
    /// above it; while charging the other way round. The precise level keeps its own time in `sampled`.
    public func refined(by exact: BatteryReading?) -> BatteryReading {
        guard let exact, abs(exact.level - level) <= Self.halfStep + 0.0001 else { return self }
        let age = measured.timeIntervalSince(exact.measured)
        guard (0..<Self.exactLifetime).contains(age) else { return self }
        if let before = exact.isPlugged, let now = isPlugged, before != now { return self }
        if age >= Self.exactFresh {
            guard let now = state, exact.state == now else { return self }
            guard now == .unplugged ? exact.level <= level : exact.level >= level else { return self }
        }
        return BatteryReading(level: exact.level, state: state, measured: measured, exact: true, sampled: exact.measured) ?? self
    }

    /// The device read just now, else the last reading while it is recent. A stored reading keeps the level only: whether
    /// the charger is still connected can't be known from it, so the state is unknown instead of a bolt that stays.
    static func latest(level: Double, state: State?, now: Date, cache: DataCache) -> (BatteryReading?, cached: Bool) {
        if let sample = BatteryReading(level: level, state: state, measured: now) {
            let exact = cache.read(BatteryReading.self, exactCacheName)
            return (cache.publish(sample.refined(by: exact), cacheName, by: \.measured), false)
        }
        guard let stored = cache.read(BatteryReading.self, cacheName), stored.usable(at: now) else { return (nil, false) }
        return (BatteryReading(level: stored.level, state: state, measured: stored.measured, exact: stored.exact, sampled: stored.sampled), true)
    }

    /// `battery.state` as a person reads it; conditions compare the name itself.
    static func words(_ state: String, language: String) -> String? {
        let text: LocalizedText
        switch State(rawValue: state) {
        case .charging: text = .localized(en: "Charging", ar: "بيشحن")
        case .full: text = .localized(en: "Fully charged", ar: "البطارية ممتلئة")
        case .unplugged: text = .localized(en: "On battery", ar: "على البطارية")
        case .notCharging: text = .localized(en: "Connected, not charging", ar: "متوصل من غير شحن")
        case nil: return nil
        }
        return text.resolved(language: language)
    }

    /// The last reading kept, whatever its age: for Diagnostics only.
    static func stored(_ cache: DataCache) -> BatteryReading? { cache.read(BatteryReading.self, cacheName) }

    /// What became of a level an automation sent.
    public enum Received: String, Codable, Sendable {
        case saved
        /// Not a number from 0 to 100.
        case invalid
        /// More than a rounding step away from what the device says at the same moment: a wrong variable in the shortcut.
        case mismatch
        case notSaved
    }

    static func receive(shortcut value: Double, charging: Bool?, device: (level: Double, state: State?), now: Date, cache: DataCache) -> Received {
        let state = device.state ?? charging.map { $0 ? .charging : .unplugged }
        guard let reading = BatteryReading.exact(shortcut: value, state: state, measured: now) else { return .invalid }
        // The device's own value can be a moment behind; one more step is allowed for that.
        if (0...1).contains(device.level), abs(reading.level - device.level) > halfStep + 0.05 { return .mismatch }
        return (try? cache.write(reading, exactCacheName)) != nil ? .saved : .notSaved
    }

    /// The catalog's values, all from this one reading (ADR-068).
    func live(at now: Date) -> [String: BindingResolver.Value] {
        var live: [String: BindingResolver.Value] = [
            "battery.symbol": .text(DeviceFormat.batterySymbol(level)),
            "battery.lastUpdated": .date(levelMeasured),
            "battery.isStale": DeviceFormat.bool(isStale(at: now)),
            "battery.isExact": DeviceFormat.bool(exact == true),
        ]
        live["battery.state"] = .text(state?.rawValue ?? "unknown")
        live["battery.charging"] = isCharging.map(DeviceFormat.bool)
        live["battery.plugged"] = isPlugged.map(DeviceFormat.bool)
        return live
    }
}
