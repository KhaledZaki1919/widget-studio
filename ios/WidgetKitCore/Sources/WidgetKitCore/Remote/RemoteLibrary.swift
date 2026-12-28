import CryptoKit
import Foundation

/// Templates published from the dashboard (ADR-053): JSON specs, the same data the bundled templates are, drawn by the
/// same renderer after the same checks. A file that fails a check is left out; it never reaches a screen or a widget.
public enum RemoteLibrary {
    public enum Status: String, Codable, Sendable { case published, hidden, disabled, archived }

    /// Remote ids live in their own space, so they can't replace a bundled template.
    public static let prefix = "remote."
    public static let maxTemplates = 300
    public static let maxTemplateBytes = 200_000
    static let maxIndexBytes = 400_000

    public struct Item: Codable, Sendable, Equatable {
        public let id: String
        public let sha256: String
        public let status: Status
        public let access: TemplateAccess
        public let topics: [String]?

        public init(id: String, sha256: String, status: Status = .published, access: TemplateAccess = .free, topics: [String]? = nil) {
            self.id = id
            self.sha256 = sha256
            self.status = status
            self.access = access
            self.topics = topics
        }
    }

    public struct Index: Codable, Sendable, Equatable {
        public var schemaVersion = 1
        public var revision: Int
        /// In gallery order.
        public var templates: [Item]

        public init(revision: Int, templates: [Item]) {
            self.revision = revision
            self.templates = templates
        }

        var isValid: Bool {
            schemaVersion == 1 && templates.count <= maxTemplates && Set(templates.map(\.id)).count == templates.count
                && templates.allSatisfy { isRemote($0.id) && SpecValidatorID.isValid($0.id) && RemoteConfiguration.isDigest($0.sha256) }
        }
    }

    /// What is installed: the index, which file each template came from, and what this app version couldn't use.
    struct State: Codable, Equatable {
        var index: Index
        var appVersion: String
        var installed: [String: String] = [:]
        var refused: [String: String] = [:]
    }

    public enum SyncError: Error, Equatable, Sendable { case badIndex, badTemplate }

    public struct Report: Sendable, Equatable {
        public var added: [String] = []
        /// Id and reason, for Diagnostics.
        public var refused: [String: String] = [:]
        public var changed = false
    }

    public static func isRemote(_ id: String) -> Bool { id.hasPrefix(prefix) }

    // MARK: Reading

    static func directory(_ location: StoreLocation) -> URL { location.directory.appendingPathComponent("RemoteLibrary", isDirectory: true) }

    static func file(_ id: String, _ location: StoreLocation) -> URL? {
        guard isRemote(id), SpecValidatorID.isValid(id) else { return nil }
        return directory(location).appendingPathComponent(id + ".json")
    }

    static func state(_ location: StoreLocation) -> State? {
        guard let data = try? Data(contentsOf: directory(location).appendingPathComponent("state.json")) else { return nil }
        return try? JSONDecoder().decode(State.self, from: data)
    }

    public static func load(id: String, location: StoreLocation = AppGroupResolver.resolve()) -> Result<WidgetSpec, SpecIssues> {
        guard let file = file(id, location), let data = try? Data(contentsOf: file), data.count <= maxTemplateBytes * 2 else {
            return .failure(SpecIssues([SpecIssue("", "template \(id) is not on this device")]))
        }
        return SpecValidator().validate(data: data)
    }

    /// Published templates that are here and valid, in the dashboard's order.
    public static func templates(location: StoreLocation = AppGroupResolver.resolve()) -> [WidgetSpec] {
        guard let state = state(location) else { return [] }
        return state.index.templates.filter { $0.status == .published && state.installed[$0.id] != nil }
            .compactMap { try? load(id: $0.id, location: location).get() }
    }

    /// Every listed template by id, for `RemoteControls`. The library lies beside the cache's folder.
    static func items(_ cache: DataCache) -> [String: Item] {
        let location = StoreLocation(directory: cache.directory.deletingLastPathComponent(), appGroupID: nil, source: nil)
        return Dictionary((state(location)?.index.templates ?? []).map { ($0.id, $0) }) { first, _ in first }
    }

    public static func refused(location: StoreLocation = AppGroupResolver.resolve()) -> [String: String] { state(location)?.refused ?? [:] }

    // MARK: Installing

    public static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    /// A template file as this app draws it: a template spec, or a widget JSON as Use another AI delivers it.
    static func convert(_ data: Data, id: String) throws -> WidgetSpec {
        guard data.count <= maxTemplateBytes, case .object(let object)? = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw SpecIssues([SpecIssue("", "not a JSON object")])
        }
        if object["schemaVersion"] != nil {
            var spec = try SpecValidator().validate(data: data).get()
            spec.id = id
            return try SpecValidator().validate(spec).get()
        }
        let text = String(decoding: data, as: UTF8.self)
        do {
            var spec = try AIWidgetParser.parseWidget(text, options: GenerationOptions(mode: .recreate), id: id, enforceLayout: false).spec
            spec.id = id
            return try SpecValidator().validate(spec).get()
        } catch let error as AIValidationError { throw SpecIssues([SpecIssue("", error.description)]) }
    }

    /// Brings the device to the list `target` names. `fetch` gets "libraryIndexes/<name>" or "templateBlobs/<sha256>".
    /// The list is stored last: when a download fails, everything stays as it was and the next refresh tries again.
    /// Files of templates that left the list stay, so a widget already placed goes on.
    public static func sync(to target: RemoteConfiguration.Library, environment: RemoteConfiguration.Environment, appVersion: String,
                            location: StoreLocation = AppGroupResolver.resolve(),
                            fetch: @Sendable (String) async throws -> Data) async throws -> Report {
        var report = Report()
        let old = state(location)
        guard target.revision > 0 else { return report }
        // A new app version may read what the last one refused.
        if let old, old.index.revision == target.revision, old.appVersion == appVersion { return report }
        let data = try await fetch("libraryIndexes/\(environment.rawValue)-\(target.revision)")
        guard data.count <= maxIndexBytes, digest(data) == target.sha256, let index = try? JSONDecoder().decode(Index.self, from: data),
              index.isValid, index.revision == target.revision else { throw SyncError.badIndex }
        var new = State(index: index, appVersion: appVersion)
        for item in index.templates {
            if old?.installed[item.id] == item.sha256, (try? load(id: item.id, location: location).get()) != nil {
                new.installed[item.id] = item.sha256
                continue
            }
            guard item.status == .published, let file = file(item.id, location) else { continue }
            if old?.refused[item.id] != nil, old?.appVersion == appVersion, old?.index.templates.contains(where: { $0.id == item.id && $0.sha256 == item.sha256 }) == true {
                new.refused[item.id] = old?.refused[item.id]
                continue
            }
            let content = try await fetch("templateBlobs/\(item.sha256)")
            guard digest(content) == item.sha256 else { throw SyncError.badTemplate }
            do {
                try FileProtection.write(JSONEncoder().encode(convert(content, id: item.id)), to: file)
                new.installed[item.id] = item.sha256
                report.added.append(item.id)
            } catch let issues as SpecIssues {
                new.refused[item.id] = String(issues.description.prefix(300))
                // An update that can't be used leaves the version that works.
                if let previous = old?.installed[item.id] { new.installed[item.id] = previous }
            }
        }
        try FileProtection.write(JSONEncoder().encode(new), to: directory(location).appendingPathComponent("state.json"))
        RemoteControls.forget()
        report.refused = new.refused
        report.changed = new != old
        return report
    }
}
