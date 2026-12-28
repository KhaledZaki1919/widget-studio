import FirebaseCore
import FirebaseRemoteConfig
import Foundation

/// Firebase Remote Config as a stream of texts: one parameter that holds the whole configuration (ADR-053). What the
/// text means, and whether it may be used, is decided by the app's own checks.
public final class RemoteConfigSource: @unchecked Sendable {
    private let config: RemoteConfig
    private let key: String
    private var listener: ConfigUpdateListenerRegistration?
    public let projectID: String
    public let apiKey: String

    /// Nil without a usable `GoogleService-Info.plist`: the app then runs on its embedded defaults.
    public init?(plist: URL, key: String, minimumFetchInterval: TimeInterval) {
        guard let options = FirebaseOptions(contentsOfFile: plist.path), let projectID = options.projectID, let apiKey = options.apiKey else { return nil }
        if FirebaseApp.app() == nil { FirebaseApp.configure(options: options) }
        self.projectID = projectID
        self.apiKey = apiKey
        self.key = key
        config = RemoteConfig.remoteConfig()
        let settings = RemoteConfigSettings()
        settings.minimumFetchInterval = minimumFetchInterval
        settings.fetchTimeout = 15
        config.configSettings = settings
    }

    /// The newest value, or nil when it can't be reached or was never published.
    public func fetch() async -> Data? {
        await withCheckedContinuation { continuation in
            config.fetchAndActivate { [self] _, error in
                continuation.resume(returning: error == nil ? value : nil)
            }
        }
    }

    /// Published changes, within seconds while the app is open. Firebase closes the connection in the background.
    public func listen(_ onChange: @escaping @Sendable (Data) -> Void) {
        guard listener == nil else { return }
        listener = config.addOnConfigUpdateListener { [weak self] update, error in
            guard let self, error == nil, update?.updatedKeys.contains(self.key) == true else { return }
            self.config.activate { [weak self] _, error in
                if error == nil, let data = self?.value { onChange(data) }
            }
        }
    }

    private var value: Data? {
        let value = config.configValue(forKey: key)
        return value.source == .remote ? value.dataValue : nil
    }
}
