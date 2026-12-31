import Foundation
import Darwin

/// Small JSON files for live data (ADR-016): `<container>/Data/<name>.json`, in the container the
/// resolver picks. Without an App Group the app and the widget each have their own; with one
/// (developer mode) they share it, so settings and caches reach the widget with no extra code.
public struct DataCache: Sendable {
    public let directory: URL

    public init(location: StoreLocation = AppGroupResolver.resolve()) {
        directory = location.directory.appendingPathComponent("Data", isDirectory: true)
    }

    init(directory: URL) {
        self.directory = directory
    }

    public func read<Value: Decodable>(_ type: Value.Type, _ name: String) -> Value? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? Self.decoder.decode(type, from: data)
    }

    public func write<Value: Encodable>(_ value: Value, _ name: String) throws {
        try FileProtection.write(try Self.encoder.encode(value), to: url(name))
    }

    // Atomic replacement prevents torn reads. The stable sidecar also serializes read/compare/write across processes.
    // One lock per file (ADR-068): a slow writer of prices or the reload log never holds up a tap. Never hold it over an await.
    func transaction<T>(_ name: String, _ body: () throws -> T) throws -> T {
        let locks = directory.appendingPathComponent(".locks", isDirectory: true)
        try FileManager.default.createDirectory(at: locks, withIntermediateDirectories: true)
        let fd = open(locks.appendingPathComponent(name).path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw POSIXError(.EIO) }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    /// One mutation per tap, including concurrent actions from two widget instances.
    @discardableResult
    public func modify<T: Codable>(_ name: String, initial: T, change: (inout T) -> Void) throws -> T {
        try transaction(name) {
            let saved = read(T.self, name)
            if saved == nil { keepUnreadable(name) }
            var state = saved ?? initial
            change(&state)
            try write(state, name)
            return state
        }
    }

    /// A file this version can't read (cut short, or written by a newer app) is set aside before the first write,
    /// never overwritten: `<name>.unreadable.json`. The oldest copy stays.
    func keepUnreadable(_ name: String) {
        guard FileManager.default.fileExists(atPath: url(name).path) else { return }
        let copy = url(name + ".unreadable")
        guard !FileManager.default.fileExists(atPath: copy.path) else { return }
        try? FileManager.default.copyItem(at: url(name), to: copy)
    }

    public func publish<T: Codable>(_ candidate: T, _ name: String, by timestamp: KeyPath<T, Date>) -> T {
        (try? transaction(name) {
            if let current = read(T.self, name), current[keyPath: timestamp] >= candidate[keyPath: timestamp],
               current[keyPath: timestamp] <= Date.now { return current }
            try write(candidate, name)
            return candidate
        }) ?? candidate
    }

    func merge<T: Codable>(_ values: [String: T], _ name: String, by timestamp: KeyPath<T, Date>) -> [String: T] {
        (try? transaction(name) {
            var latest = read([String: T].self, name) ?? [:]
            latest.merge(values) { a, b in
                a[keyPath: timestamp] >= b[keyPath: timestamp] && a[keyPath: timestamp] <= Date.now ? a : b
            }
            try write(latest, name)
            return latest
        }) ?? values
    }

    public func remove(_ name: String) {
        try? FileManager.default.removeItem(at: url(name))
    }

    func url(_ name: String) -> URL {
        directory.appendingPathComponent("\(name).json")
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.timeIntervalSinceReferenceDate)
        }
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let seconds = try? container.decode(Double.self) { return Date(timeIntervalSinceReferenceDate: seconds) }
            let legacy = try container.decode(String.self)
            guard let date = ISO8601DateFormatter().date(from: legacy) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid timestamp")
            }
            return date
        }
        return decoder
    }
}

/// User settings (brief §7.6). Saved in the store's container: in store mode the widget only
/// sees its own (defaults); with an App Group it sees the app's.
public struct AppSettings: Codable, Sendable, Equatable {
    public enum TemperatureUnit: String, Codable, Sendable, CaseIterable {
        case celsius, fahrenheit
    }

    public var temperatureUnit: TemperatureUnit = .celsius
    /// adhan-swift method name (`PrayerCalculator.methods`).
    public var prayerMethod: String = PrayerCalculator.defaultMethod
    /// Daily steps that count for the streak and the month grid.
    public var stepGoal: Int = 8000
    /// Default clock for designs without their own choice (ADR-017).
    public var clockFormat: ClockFormat = .device
    /// Tasbeeh dhikr list; nil = `CounterState.defaultDhikrs`.
    public var dhikrs: [String]?
    /// Move to the next dhikr after the target (the tasbeeh template's `target`, 33).
    public var tasbeehAutoAdvance = true

    /// The dhikr list the counter cycles through.
    public var dhikrList: [String] { CounterState.usable(dhikrs ?? []) }

    public init() {}

    public static let cacheName = "settings"

    public static func load(_ cache: DataCache = DataCache()) -> AppSettings {
        cache.read(AppSettings.self, cacheName) ?? AppSettings()
    }

    public func save(_ cache: DataCache = DataCache()) throws {
        try cache.write(self, Self.cacheName)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        temperatureUnit = (try? container.decode(TemperatureUnit.self, forKey: .temperatureUnit)) ?? .celsius
        prayerMethod = (try? container.decode(String.self, forKey: .prayerMethod)) ?? PrayerCalculator.defaultMethod
        stepGoal = (try? container.decode(Int.self, forKey: .stepGoal)) ?? 8000
        clockFormat = (try? container.decode(ClockFormat.self, forKey: .clockFormat)) ?? .device
        dhikrs = try? container.decode([String].self, forKey: .dhikrs)
        tasbeehAutoAdvance = (try? container.decode(Bool.self, forKey: .tasbeehAutoAdvance)) ?? true
    }
}

/// The last known location (from the app, or from the widget's own fix).
public struct StoredLocation: Codable, Sendable, Equatable {
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double?
    /// Reverse-geocoded place name, in the language it was looked up in.
    public var city: LocalizedText?
    public var updated: Date

    public init(latitude: Double, longitude: Double, altitude: Double?, city: LocalizedText? = nil, updated: Date) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.city = city
        self.updated = updated
    }

    public static let cacheName = "location"

    /// Kilometres to another point (haversine), for "has the device moved".
    public func distance(toLatitude lat: Double, longitude lon: Double) -> Double {
        let radius = 6371.0
        let dLat = (lat - latitude) * .pi / 180
        let dLon = (lon - longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(latitude * .pi / 180) * cos(lat * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return radius * 2 * atan2(a.squareRoot(), (1 - a).squareRoot())
    }
}
