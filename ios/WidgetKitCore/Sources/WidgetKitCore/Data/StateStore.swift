import Foundation

/// Where the widgets' variables are kept: one small file for each record (`<Data>/state-<scope>.json`, ADR-068), so a tap
/// reads and writes its own widget only, however many widgets there are and however long they have been counting. Until
/// then all of them shared `widget-state.json`: that file is still read for records not written since, and never changed.
public struct StateStore: Sendable {
    let cache: DataCache

    public init(_ cache: DataCache = DataCache()) {
        self.cache = cache
    }

    struct Record: Codable, Equatable {
        /// The record's name: the file's may be shortened.
        var scope: String
        var values: [String: WidgetStates.Stored]
        var journal: [WidgetStates.Entry]
        /// One more with every change: a later one is newer, whatever the clock says.
        var revision: Int

        enum CodingKeys: String, CodingKey { case scope, values, journal, revision }

        init(scope: String, values: [String: WidgetStates.Stored] = [:], journal: [WidgetStates.Entry] = [], revision: Int = 0) {
            self.scope = scope
            self.values = values
            self.journal = journal
            self.revision = revision
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            scope = try container.decode(String.self, forKey: .scope)
            values = try container.decode([String: WidgetStates.Stored].self, forKey: .values)
            // A journal this version can't read costs an undo, never the values.
            journal = (try? container.decodeIfPresent([WidgetStates.Entry].self, forKey: .journal)) ?? []
            revision = (try? container.decodeIfPresent(Int.self, forKey: .revision)) ?? 0
        }
    }

    static let prefix = "state-"

    /// A design's id, a template's id: letters, digits, dots and dashes stay, anything else is escaped.
    static func name(_ scope: String) -> String {
        let safe = scope.unicodeScalars.map { scalar -> String in
            ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar) || scalar == "-" || scalar == "."
                ? String(scalar) : "_" + String(scalar.value, radix: 16) + "_"
        }.joined()
        guard safe.count > 100 else { return prefix + safe }
        // File names end at 255 bytes; FNV-1a tells two long names with one beginning apart.
        let hash = scope.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return prefix + safe.prefix(80) + "-" + String(hash, radix: 16)
    }

    /// One tap: read, change and written before this returns, one after the other for the same record, in any process.
    /// The revision after it, and whether the tap changed anything.
    @discardableResult
    public func run(_ tap: StateTap, at date: Date = .now, zone: TimeZone = .current) throws -> (revision: Int, changed: Bool) {
        let name = Self.name(tap.scope)
        return try cache.transaction(name) {
            var record = stored(tap.scope, name) ?? Record(scope: tap.scope)
            var states = WidgetStates(record)
            states.run(tap, at: date, zone: zone)
            let values = states.scopes[tap.scope] ?? [:], journal = states.journal[tap.scope] ?? []
            guard values != record.values || journal != record.journal else { return (record.revision, false) }
            if cache.read(Record.self, name) == nil { cache.keepUnreadable(name) }
            record.values = values
            record.journal = journal
            record.revision += 1
            try cache.write(record, name)
            return (record.revision, true)
        }
    }

    /// The records of `scopes` only: what one widget needs.
    public func load(_ scopes: Set<String>) -> WidgetStates {
        var states = WidgetStates()
        for scope in scopes {
            guard let record = stored(scope, Self.name(scope)) else { continue }
            states.add(record)
        }
        return states
    }

    /// Every record (the app's lists and previews).
    public func load() -> WidgetStates {
        var states = cache.read(WidgetStates.self, WidgetStates.cacheName) ?? WidgetStates()
        let files = (try? FileManager.default.contentsOfDirectory(at: cache.directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(Self.prefix) && !file.lastPathComponent.contains(".unreadable") {
            if let record = cache.read(Record.self, file.deletingPathExtension().lastPathComponent) { states.add(record) }
        }
        return states
    }

    private func stored(_ scope: String, _ name: String) -> Record? {
        if let record = cache.read(Record.self, name) { return record }
        // Counted before ADR-068, not since.
        guard let old = cache.read(WidgetStates.self, WidgetStates.cacheName), let values = old.scopes[scope] else { return nil }
        return Record(scope: scope, values: values, journal: old.journal[scope] ?? [])
    }
}

extension WidgetStates {
    init(_ record: StateStore.Record) {
        self.init()
        add(record)
    }

    mutating func add(_ record: StateStore.Record) {
        scopes[record.scope] = record.values.isEmpty ? nil : record.values
        journal[record.scope] = record.journal.isEmpty ? nil : record.journal
        revisions[record.scope] = record.revision
    }

    /// Every widget's values.
    public static func load(_ cache: DataCache = DataCache()) -> WidgetStates { StateStore(cache).load() }
}
