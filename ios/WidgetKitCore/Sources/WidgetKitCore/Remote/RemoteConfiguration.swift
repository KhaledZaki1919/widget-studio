import Foundation

/// What the owner can switch from the dashboard without a release (ADR-053). A switch only turns off what this build
/// already contains; it never adds code (App Review 2.5.2).
public enum RemoteFeature: String, Sendable, CaseIterable {
    /// Create from image with the user's own key.
    case aiCreation
    /// Instructions for another AI.
    case externalAI
    case widgetImport
    case widgetExport
    case music
    case shortcuts
    case liveActivity
    /// Data sources.
    case weather, health, markets, feeds
    case homeTemplates, lockTemplates
    /// Templates published from the dashboard.
    case remoteLibrary
    /// Buying Pro. What is already owned never depends on it.
    case purchases
}

/// The remote configuration (ADR-053): plain data, one JSON object. Everything has an embedded default, and a document
/// with one wrong value is refused as a whole, so a half-applied configuration can't exist.
public struct RemoteConfiguration: Codable, Sendable, Equatable {
    public static let supportedSchema = 1
    public static let maxBytes = 200_000

    public enum Environment: String, Codable, Sendable, CaseIterable { case development, testflight, production }

    public struct Text: Codable, Sendable, Equatable {
        public var en: String
        public var ar: String

        public init(en: String, ar: String) {
            self.en = en
            self.ar = ar
        }

        public func resolved(language: String) -> String { language.hasPrefix("ar") ? ar : en }
        public var isEmpty: Bool { en.isEmpty && ar.isEmpty }
    }

    public struct Rule: Codable, Sendable, Equatable {
        public var enabled: Bool
        /// Percent of installs that have the feature.
        public var rollout: Int
        /// The rule's `enabled` and `rollout` count only in these app versions, both inclusive; others have the feature.
        public var minVersion: String?
        public var maxVersion: String?
        public var message: Text?

        public init(enabled: Bool = true, rollout: Int = 100, minVersion: String? = nil, maxVersion: String? = nil, message: Text? = nil) {
            self.enabled = enabled
            self.rollout = rollout
            self.minVersion = minVersion
            self.maxVersion = maxVersion
            self.message = message
        }
    }

    public struct Limits: Codable, Sendable, Equatable {
        public var freeDesigns = FeatureAccess.freeDesigns
        public init() {}
    }

    /// Ads (ADR-054): everything is off until the owner switches it on. Who is Pro never sees one, whatever this says.
    public struct Ads: Codable, Sendable, Equatable {
        /// The switch above all formats.
        public var enabled = false
        public var native = false
        public var rewarded = false
        public var interstitial = false
        /// Templates between two native ads.
        public var nativeInterval = 15
        public var nativeMaxPerSession = 2
        public var interstitialMaxPerSession = 1
        public var interstitialCooldownSeconds = 900
        /// How long a rewarded ad opens a Pro template.
        public var rewardedHours = 24
        /// Also wait for Google's signed callback to the owner's server before a reward counts.
        public var rewardedServerCheck = false
        /// Percent of installs that can see ads.
        public var rollout = 0
        public init() {}
    }

    public struct Paywall: Codable, Sendable, Equatable {
        /// Offers Pro when the app opens. Off: only the user's own taps open the paywall.
        public var launchPrompt = false
        public var everyDays = 7
        public init() {}
    }

    public struct Templates: Codable, Sendable, Equatable {
        /// Not offered; placed widgets go on.
        public var hidden: [String] = []
        /// Not offered and not drawn from the library; saved designs go on.
        public var disabled: [String] = []
        public var featured: [String] = []
        public var recommended: [String] = []
        public init() {}
    }

    public struct Maintenance: Codable, Sendable, Equatable {
        public var active = false
        public var message = Text(en: "", ar: "")
        public init() {}
    }

    public struct Update: Codable, Sendable, Equatable {
        public enum Mode: String, Codable, Sendable { case off, optional, critical }
        public var mode = Mode.off
        public var latestVersion: String?
        /// Below it the notice is critical, whatever `mode` says (unless it is off).
        public var minimumVersion: String?
        public var notes = Text(en: "", ar: "")
        public var url: String?
        public init() {}
    }

    /// The published template list this configuration goes with.
    public struct Library: Codable, Sendable, Equatable {
        public var revision = 0
        public var sha256 = ""
        public init() {}
    }

    public var schemaVersion = supportedSchema
    public var environment: Environment
    /// Grows with every publish, a rollback included. 0 is the embedded default.
    public var revision = 0
    public var features: [String: Rule] = [:]
    public var limits = Limits()
    /// Pro tools by reason: "pro" (default) or "free" for everyone. It can only open a tool, never close a free one.
    public var access: [String: TemplateAccess] = [:]
    public var ads = Ads()
    public var paywall = Paywall()
    public var templates = Templates()
    public var maintenance = Maintenance()
    public var update = Update()
    public var library = Library()

    /// Launch defaults: every existing feature on; ads, launch paywall and update notices off.
    public init(environment: Environment = .production) { self.environment = environment }

    // MARK: Reading

    // Missing sections take their defaults, so an older app reads a newer document and the reverse.
    private enum CodingKeys: String, CodingKey {
        case schemaVersion, environment, revision, features, limits, access, ads, paywall, templates, maintenance, update, library
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(environment: try values.decode(Environment.self, forKey: .environment))
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        revision = try values.decode(Int.self, forKey: .revision)
        features = try values.decodeIfPresent([String: Rule].self, forKey: .features) ?? [:]
        limits = try values.decodeIfPresent(Limits.self, forKey: .limits) ?? limits
        access = try values.decodeIfPresent([String: TemplateAccess].self, forKey: .access) ?? [:]
        ads = try values.decodeIfPresent(Ads.self, forKey: .ads) ?? ads
        paywall = try values.decodeIfPresent(Paywall.self, forKey: .paywall) ?? paywall
        templates = try values.decodeIfPresent(Templates.self, forKey: .templates) ?? templates
        maintenance = try values.decodeIfPresent(Maintenance.self, forKey: .maintenance) ?? maintenance
        update = try values.decodeIfPresent(Update.self, forKey: .update) ?? update
        library = try values.decodeIfPresent(Library.self, forKey: .library) ?? library
    }

    public enum Problem: Error, Equatable, Sendable {
        case tooLarge
        case unreadable
        case newerSchema
        case wrongEnvironment
        case invalid(String)
    }

    public static func parse(_ data: Data, environment: Environment) throws -> RemoteConfiguration {
        guard data.count <= maxBytes else { throw Problem.tooLarge }
        struct Header: Decodable { let schemaVersion: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw Problem.unreadable }
        guard header.schemaVersion <= supportedSchema else { throw Problem.newerSchema }
        guard let value = try? JSONDecoder().decode(RemoteConfiguration.self, from: data) else { throw Problem.unreadable }
        guard value.environment == environment else { throw Problem.wrongEnvironment }
        if let issue = value.issue { throw Problem.invalid(issue) }
        return value
    }

    /// The first value outside its range; nil when all is well. The dashboard's backend checks the same rules.
    var issue: String? {
        if schemaVersion < 1 { return "schemaVersion" }
        if revision < 1 { return "revision" }
        // Features this version doesn't know are fine: they belong to a newer app.
        for (name, rule) in features {
            if !(0...100).contains(rule.rollout) { return "features.\(name).rollout" }
            for version in [rule.minVersion, rule.maxVersion].compactMap({ $0 }) where AppVersion(version) == nil { return "features.\(name).version" }
            if let message = rule.message, !Self.fits(message) { return "features.\(name).message" }
        }
        if !(1...500).contains(limits.freeDesigns) { return "limits.freeDesigns" }
        if !(5...100).contains(ads.nativeInterval) { return "ads.nativeInterval" }
        if !(0...10).contains(ads.nativeMaxPerSession) { return "ads.nativeMaxPerSession" }
        if !(0...5).contains(ads.interstitialMaxPerSession) { return "ads.interstitialMaxPerSession" }
        if !(60...86_400).contains(ads.interstitialCooldownSeconds) { return "ads.interstitialCooldownSeconds" }
        if !(1...168).contains(ads.rewardedHours) { return "ads.rewardedHours" }
        if !(0...100).contains(ads.rollout) { return "ads.rollout" }
        if !(1...365).contains(paywall.everyDays) { return "paywall.everyDays" }
        for list in [templates.hidden, templates.disabled, templates.featured, templates.recommended]
        where list.count > 300 || !list.allSatisfy(SpecValidatorID.isValid) { return "templates" }
        if !Self.fits(maintenance.message) || (maintenance.active && maintenance.message.isEmpty) { return "maintenance.message" }
        for version in [update.latestVersion, update.minimumVersion].compactMap({ $0 }) where AppVersion(version) == nil { return "update.version" }
        if !Self.fits(update.notes, max: 2_000) { return "update.notes" }
        if let url = update.url, Self.storeURL(url) == nil { return "update.url" }
        if library.revision < 0 || (library.revision > 0 && !Self.isDigest(library.sha256)) { return "library" }
        return nil
    }

    private static func fits(_ text: Text, max: Int = 300) -> Bool { text.en.count <= max && text.ar.count <= max }

    static func isDigest(_ text: String) -> Bool { text.count == 64 && text.allSatisfy { "0123456789abcdef".contains($0) } }

    /// Only Apple's own pages: a wrong or stolen configuration can't send users anywhere else.
    public static func storeURL(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https", url.user == nil, url.port == nil,
              let host = url.host()?.lowercased(), ["apps.apple.com", "testflight.apple.com"].contains(host) else { return nil }
        return url
    }
}

/// "1.2.3" compared by number, so 1.10 is newer than 1.9.
public struct AppVersion: Comparable, Sendable {
    let parts: [Int]

    public init?(_ text: String) {
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(pieces.count) else { return nil }
        var numbers: [Int] = []
        for piece in pieces {
            guard !piece.isEmpty, piece.count <= 6, piece.allSatisfy({ ("0"..."9").contains($0) }), let number = Int(piece) else { return nil }
            numbers.append(number)
        }
        parts = numbers + Array(repeating: 0, count: 4 - numbers.count)
    }

    public static func < (left: AppVersion, right: AppVersion) -> Bool { left.parts.lexicographicallyPrecedes(right.parts) }
}
