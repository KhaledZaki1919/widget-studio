import Foundation

/// The last configuration that passed every check, in the shared container (ADR-053). Without one, or when it can't be
/// read, the embedded defaults apply. It holds no user data, and nothing here ever touches designs or purchases.
public struct RemoteConfigStore: Sendable {
    public enum Outcome: Equatable, Sendable {
        case applied
        /// The same document again.
        case unchanged
        /// Older than the one in use: a cached or replayed answer.
        case outdated
        case refused(RemoteConfiguration.Problem)
        case notSaved
    }

    static let fileName = "remote-config"
    static let installName = "remote-install"
    let cache: DataCache
    public let environment: RemoteConfiguration.Environment
    let appVersion: String

    public init(location: StoreLocation = AppGroupResolver.resolve()) {
        self.init(cache: DataCache(location: location), environment: Self.environment(),
                  appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
    }

    init(cache: DataCache, environment: RemoteConfiguration.Environment, appVersion: String) {
        self.cache = cache
        self.environment = environment
        self.appVersion = appVersion
    }

    /// Debug builds, TestFlight and the App Store each have their own configuration. App Review installs with a
    /// TestFlight receipt, so it sees the testflight one.
    static func environment(bundle: Bundle = .main) -> RemoteConfiguration.Environment {
        #if DEBUG
        return .development
        #else
        // The extension has no receipt of its own; it takes the app's word (`ownerEnvironment`).
        if let stored = DataCache().read(String.self, "remote-environment").flatMap({ RemoteConfiguration.Environment(rawValue: $0) }), bundle.bundlePath.hasSuffix(".appex") {
            return stored
        }
        return bundle.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" ? .testflight : .production
        #endif
    }

    /// The app tells the extension which configuration is meant.
    public func shareEnvironment() {
        guard cache.read(String.self, "remote-environment") != environment.rawValue else { return }
        try? cache.write(environment.rawValue, "remote-environment")
    }

    public func configuration() -> RemoteConfiguration {
        guard let stored = cache.read(RemoteConfiguration.self, Self.fileName), stored.schemaVersion <= RemoteConfiguration.supportedSchema,
              stored.environment == environment, stored.issue == nil else { return RemoteConfiguration(environment: environment) }
        return stored
    }

    public func controls() -> RemoteControls {
        RemoteControls(configuration: configuration(), appVersion: appVersion, installID: installID(), library: RemoteLibrary.items(cache))
    }

    private func installID() -> String {
        if let known = cache.read(String.self, Self.installName), !known.isEmpty { return known }
        let made = UUID().uuidString
        try? cache.write(made, Self.installName)
        return made
    }

    /// Checks a received document and keeps it. A refused one changes nothing: the last good one stays in use.
    @discardableResult
    public func accept(_ data: Data) -> Outcome {
        let new: RemoteConfiguration
        do { new = try RemoteConfiguration.parse(data, environment: environment) } catch let problem as RemoteConfiguration.Problem {
            return .refused(problem)
        } catch { return .refused(.unreadable) }
        let old = configuration()
        if new == old { return .unchanged }
        guard new.revision > old.revision else { return .outdated }
        do { try cache.write(new, Self.fileName) } catch { return .notSaved }
        RemoteControls.forget()
        return .applied
    }
}
