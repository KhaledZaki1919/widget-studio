import Foundation
import Observation
import RemoteConfigKit
import WidgetKitCore

/// The app's side of the remote configuration (ADR-053). It starts on what is stored, asks the server in the background
/// and never makes a screen wait. Without Firebase's file, a network or a valid answer, the stored or embedded values stay.
@MainActor
@Observable
final class RemoteModel {
    static let shared = RemoteModel()

    private(set) var controls: RemoteControls
    /// The dashboard's templates on this device, valid and in order.
    private(set) var templates: [WidgetSpec]
    private(set) var lastResult = "embedded"

    @ObservationIgnored private let store = RemoteConfigStore()
    @ObservationIgnored private var source: RemoteConfigSource?
    @ObservationIgnored private var syncing: Task<Void, Never>?
    @ObservationIgnored private var syncAgain = false

    private init() {
        controls = store.controls()
        templates = RemoteLibrary.templates()
        store.shareEnvironment()
    }

    var environment: String { store.environment.rawValue }
    /// The owner's public documents; nil without Firebase.
    var documents: PublishedDocuments? { source.map { PublishedDocuments(project: $0.projectID, apiKey: $0.apiKey) } }

    /// Once at launch, after the first screen is up.
    func start() {
        guard source == nil, !Self.isTesting, let plist = Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist") else { return }
        // Updates arrive through the listener; the interval only spares a request on every return to the app.
        source = RemoteConfigSource(plist: plist, key: "ws_config_" + environment, minimumFetchInterval: store.environment == .development ? 0 : 900)
        source?.listen { data in Task { @MainActor in RemoteModel.shared.receive(data) } }
        refresh()
    }

    /// At launch and whenever the app comes to the foreground.
    func refresh() {
        guard let source else { return }
        Task {
            if let data = await source.fetch() { receive(data) } else { lastResult = "unreachable" }
            syncLibrary()
        }
    }

    private func receive(_ data: Data) {
        let outcome = store.accept(data)
        lastResult = "\(outcome)"
        guard outcome == .applied else { return }
        update()
        syncLibrary()
    }

    private func update() {
        let old = controls
        controls = store.controls()
        // Foreground reloads don't count against the widgets' daily budget, but only a visible change is worth one.
        if controls.changesWidgets(from: old) { AppReloads.all("remote configuration \(controls.configuration.revision)") }
    }

    // MARK: Templates

    /// One at a time; a newer list that arrives meanwhile gets its own pass.
    private func syncLibrary() {
        guard let documents, controls.isOn(.remoteLibrary) else { return }
        guard syncing == nil else {
            syncAgain = true
            return
        }
        let (target, version, environment) = (controls.configuration.library, controls.appVersion, store.environment)
        syncing = Task {
            let report = await Task.detached(priority: .utility) {
                try? await RemoteLibrary.sync(to: target, environment: environment, appVersion: version) { try await documents.data($0) }
            }.value
            syncing = nil
            if report?.changed == true {
                templates = RemoteLibrary.templates()
                update()
            }
            if syncAgain {
                syncAgain = false
                syncLibrary()
            }
        }
    }

    /// Tests use the embedded defaults and no network.
    private static var isTesting: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-uiTesting") || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        #else
        false
        #endif
    }

    // MARK: Notices

    private static let updateSeenKey = "remoteUpdateSeen"
    private static let promptKey = "remotePaywallShown"
    /// An optional update is offered once per version.
    private(set) var dismissedUpdate = UserDefaults.standard.string(forKey: RemoteModel.updateSeenKey)

    func dismissUpdate(_ version: String) {
        dismissedUpdate = version
        UserDefaults.standard.set(version, forKey: Self.updateSeenKey)
    }

    /// Whether to offer Pro at launch now: only when the owner switched it on, and never on the first day.
    func shouldOfferPro(to membership: Membership, now: Date = .now) -> Bool {
        let paywall = controls.configuration.paywall
        guard paywall.launchPrompt, controls.isOn(.purchases), membership.isKnown, !membership.isPro else { return false }
        guard let last = UserDefaults.standard.object(forKey: Self.promptKey) as? Date else {
            UserDefaults.standard.set(now, forKey: Self.promptKey)
            return false
        }
        guard now.timeIntervalSince(last) >= Double(paywall.everyDays) * 86_400 else { return false }
        UserDefaults.standard.set(now, forKey: Self.promptKey)
        return true
    }
}

/// Published template files, read from Firestore's public documents over plain HTTPS. The request carries no user data,
/// and every file is checked against the digest in the signed-off configuration before it is read.
struct PublishedDocuments: Sendable {
    let project: String
    let apiKey: String

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    private struct Document: Decodable {
        struct Fields: Decodable {
            struct Value: Decodable { let stringValue: String }
            let json: Value
        }
        let fields: Fields
    }

    func data(_ path: String) async throws -> Data {
        guard let url = URL(string: "https://firestore.googleapis.com/v1/projects/\(project)/databases/(default)/documents/\(path)") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "X-Goog-Api-Key")
        request.setValue(Bundle.main.bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        let (body, response) = try await Self.session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, body.count <= 1_500_000 else { throw URLError(.badServerResponse) }
        return Data(try JSONDecoder().decode(Document.self, from: body).fields.json.stringValue.utf8)
    }
}
