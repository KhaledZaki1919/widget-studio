import CryptoKit
import Foundation

public enum FeatureStatus: Sendable, Equatable {
    case available
    /// Switched off for now, with the owner's message when there is one.
    case paused(RemoteConfiguration.Text?)

    public var isAvailable: Bool { self == .available }
}

public enum UpdateNotice: Sendable, Equatable {
    case optional(version: String)
    case critical(version: String)
}

/// The configuration as it applies to this install (ADR-053). The app and the widget extension ask the same type.
public struct RemoteControls: Sendable, Equatable {
    public let configuration: RemoteConfiguration
    public let appVersion: String
    /// Random, made on this device and never sent: it only decides which side of a rollout percentage this install is on.
    public let installID: String
    /// The dashboard's templates by id.
    let library: [String: RemoteLibrary.Item]

    public init(configuration: RemoteConfiguration, appVersion: String, installID: String, library: [String: RemoteLibrary.Item] = [:]) {
        self.configuration = configuration
        self.appVersion = appVersion
        self.installID = installID
        self.library = library
    }

    public func status(_ feature: RemoteFeature) -> FeatureStatus {
        guard let rule = configuration.features[feature.rawValue], applies(rule) else { return .available }
        return rule.enabled && Self.bucket(installID, feature.rawValue) < rule.rollout ? .available : .paused(rule.message)
    }

    public func isOn(_ feature: RemoteFeature) -> Bool { status(feature).isAvailable }

    private func applies(_ rule: RemoteConfiguration.Rule) -> Bool {
        guard let version = AppVersion(appVersion) else { return true }
        if let least = rule.minVersion.flatMap(AppVersion.init), version < least { return false }
        if let most = rule.maxVersion.flatMap(AppVersion.init), version > most { return false }
        return true
    }

    /// 0…99, always the same for one install and feature, so raising a percentage only adds installs.
    static func bucket(_ installID: String, _ feature: String) -> Int {
        let digest = SHA256.hash(data: Data((installID + ":" + feature).utf8))
        let number = digest.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return Int(number % 100)
    }

    // MARK: Free and Pro

    /// What the owner changed about the Free plan. Who owns Pro comes only from StoreKit.
    public var terms: AccessTerms {
        let open = UpgradeReason.allCases.filter { configuration.access[$0.rawValue] == .free && AccessTerms.openable.contains($0) }
        return AccessTerms(freeDesigns: configuration.limits.freeDesigns, open: Set(open))
    }

    /// A template's access now: Pro templates are Free while the owner opens them.
    public func access(_ templateID: String) -> TemplateAccess {
        if terms.open.contains(.premiumDesign) { return .free }
        return library[templateID]?.access ?? TemplateCatalog.current.access(templateID)
    }

    public func topics(_ templateID: String) -> [GalleryTopic] {
        guard let item = library[templateID] else { return TemplateCatalog.current.topics(templateID) }
        let topics = (item.topics ?? []).compactMap { GalleryTopic(rawValue: $0) }
        return topics.isEmpty ? [.more] : topics
    }

    // MARK: Ads

    /// The ad settings for this install and user (ADR-054); nil means no ad may be asked for. Pro, and a membership
    /// StoreKit hasn't confirmed yet, always get nil.
    public func ads(for membership: Membership) -> RemoteConfiguration.Ads? {
        let ads = configuration.ads
        guard ads.enabled, membership.isKnown, !membership.isPro, Self.bucket(installID, "ads") < ads.rollout else { return nil }
        return ads.native || ads.rewarded || ads.interstitial ? ads : nil
    }

    // MARK: Templates

    public func isDisabled(_ templateID: String) -> Bool {
        configuration.templates.disabled.contains(templateID) || library[templateID]?.status == .disabled
    }

    /// Whether the gallery and Edit Widget offer it.
    public func offers(_ spec: WidgetSpec) -> Bool {
        guard isOn(spec.family.isLockScreen ? .lockTemplates : .homeTemplates),
              !configuration.templates.hidden.contains(spec.id), !isDisabled(spec.id) else { return false }
        if RemoteLibrary.isRemote(spec.id), !isOn(.remoteLibrary) || library[spec.id]?.status != .published { return false }
        return isOn(.music) || !DataRequirements.groups(for: spec).contains(.media)
    }

    private var disabledTemplates: Set<String> {
        Set(configuration.templates.disabled).union(library.values.filter { $0.status == .disabled }.map(\.id))
    }

    // MARK: Data

    /// The groups a paused feature takes away from a widget's data.
    public var pausedGroups: Set<Bindings.Group> {
        var groups = Set<Bindings.Group>()
        if !isOn(.weather) { groups.insert(.weather) }
        if !isOn(.health) { groups.insert(.health) }
        if !isOn(.music) { groups.insert(.media) }
        return groups
    }

    // MARK: Updates

    public var updateNotice: UpdateNotice? {
        let update = configuration.update
        guard update.mode != .off, let current = AppVersion(appVersion) else { return nil }
        if let minimum = update.minimumVersion, let least = AppVersion(minimum), current < least {
            return .critical(version: update.latestVersion ?? minimum)
        }
        guard let latest = update.latestVersion, let newest = AppVersion(latest), current < newest else { return nil }
        return update.mode == .critical ? .critical(version: latest) : .optional(version: latest)
    }

    /// Whether placed widgets would look or act differently: only then is a reload worth asking for.
    public func changesWidgets(from old: RemoteControls) -> Bool {
        let features: [RemoteFeature] = [.weather, .health, .music, .markets, .feeds]
        return features.contains { isOn($0) != old.isOn($0) } || disabledTemplates != old.disabledTemplates || library.mapValues(\.sha256) != old.library.mapValues(\.sha256)
    }

    // MARK: Current

    /// Read from the shared container, so the extension sees what the app stored. Kept a few seconds: one timeline asks often.
    public static func current(now: Date = .now) -> RemoteControls {
        lock.lock()
        defer { lock.unlock() }
        if let cached, abs(now.timeIntervalSince(cached.read)) < 5 { return cached.value }
        let value = RemoteConfigStore().controls()
        cached = (value, now)
        return value
    }

    static func forget() {
        lock.lock()
        cached = nil
        lock.unlock()
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: (value: RemoteControls, read: Date)?
}

/// The owner's changes to the Free plan (ADR-053).
public struct AccessTerms: Sendable, Equatable {
    /// Pro tools that can be opened to everyone.
    public static let openable: Set<UpgradeReason> = [.bulkImport, .batchShare, .premiumDesign, .advancedStyle]
    public static let standard = AccessTerms()

    public let freeDesigns: Int
    public let open: Set<UpgradeReason>

    public init(freeDesigns: Int = FeatureAccess.freeDesigns, open: Set<UpgradeReason> = []) {
        self.freeDesigns = freeDesigns
        self.open = open.intersection(Self.openable)
    }
}
