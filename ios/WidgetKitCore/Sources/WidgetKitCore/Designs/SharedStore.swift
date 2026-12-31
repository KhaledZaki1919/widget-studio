import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The one storage layer for saved designs and their photos (M3, ADR-015). It writes to the App
/// Group container when the resolver finds one (shared with the widget), otherwise to the app's
/// own container. All app and widget code goes through it, so nothing changes when the App
/// Group starts working with the owner's own Apple account.
///
/// Layout: `<container>/Designs/designs.json` (all designs, newest first),
/// `<container>/Designs/Images/<file>`, the bin `<container>/Designs/trash.json` (deleted designs, kept
/// 30 days with their photos) and the photo stash `<container>/Designs/Stash/` (ADR-036).
public struct SharedStore: Sendable {
    public let location: StoreLocation
    /// One writer at a time: counting the designs and writing them is one step, so two imports can't both take the last
    /// Free place (ADR-048).
    private static let lock = NSRecursiveLock()

    /// The list is full on Free. Nothing was written.
    public enum LimitError: Error, Equatable { case designLimit }

    public init(location: StoreLocation = AppGroupResolver.resolve()) {
        self.location = location
    }

    /// True when the widget extension can read what the app saves.
    public var isShared: Bool { location.isShared }

    var folder: URL { location.directory.appendingPathComponent("Designs", isDirectory: true) }
    var designsURL: URL { folder.appendingPathComponent("designs.json") }
    var imagesFolder: URL { folder.appendingPathComponent("Images", isDirectory: true) }
    var binURL: URL { folder.appendingPathComponent("trash.json") }
    var stashFolder: URL { folder.appendingPathComponent("Stash", isDirectory: true) }

    // MARK: Designs

    /// All saved designs, most recently updated first. An unreadable file reads as empty.
    public func designs() -> [SavedDesign] {
        guard let data = try? Data(contentsOf: designsURL) else { return [] }
        if let designs = try? Self.decodeDesigns(data) { return designs.map { $0.upgradingMusicCard() } }
        // A single unreadable legacy entry must not hide valid selections in the widget.
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            try? Self.decodeDesigns(JSONSerialization.data(withJSONObject: [row])).first?.upgradingMusicCard()
        }.sorted { $0.updated > $1.updated }
    }

    private static func decodeDesigns(_ data: Data) throws -> [SavedDesign] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([SavedDesign].self, from: data).sorted { $0.updated > $1.updated }
    }

    /// Fail closed on protected or damaged storage. Never write a partial read back over the original.
    private func editableDesigns() throws -> [SavedDesign] {
        do {
            return try Self.decodeDesigns(Data(contentsOf: designsURL))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    public func design(id: String) -> SavedDesign? {
        designs().first { $0.id == id }
    }

    // MARK: One design (ADR-068)

    /// A design as one widget needs it, next to the list it was read from.
    private struct Kept: Codable {
        var stamp: Stamp
        var design: SavedDesign
    }

    /// Which `designs.json` it was: every save replaces the file, so a new one has another number, size or time.
    private struct Stamp: Codable, Equatable {
        var file: UInt64
        var size: UInt64
        var modified: Double
    }

    var keptFolder: URL { folder.appendingPathComponent("Kept", isDirectory: true) }

    private func stamp() -> Stamp? {
        guard let info = try? FileManager.default.attributesOfItem(atPath: designsURL.path), let modified = info[.modificationDate] as? Date else { return nil }
        return Stamp(file: (info[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0, size: (info[.size] as? NSNumber)?.uint64Value ?? 0,
                     modified: modified.timeIntervalSinceReferenceDate)
    }

    /// What `find` picks from the list, read alone from the second time on: a widget builds a timeline after every tap, and
    /// reading every saved design for it took longer the more there were.
    func one(_ key: String, _ find: ([SavedDesign]) -> SavedDesign?) -> SavedDesign? {
        guard let stamp = stamp() else { return nil }
        let file = keptFolder.appendingPathComponent(key + ".json")
        if let data = try? Data(contentsOf: file) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let kept = try? decoder.decode(Kept.self, from: data), kept.stamp == stamp { return kept.design.upgradingMusicCard() }
        }
        guard let design = find(designs()) else { return nil }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(Kept(stamp: stamp, design: design)) { try? FileProtection.write(data, to: file) }
        return design
    }

    /// The design a configurable widget chose: `key` is its id, whatever the case of its letters.
    public func chosen(_ key: String) -> SavedDesign? {
        let uuid = UUID(uuidString: key)
        return one("id-" + StateStore.name(key.lowercased())) { $0.first { $0.id == key || (uuid != nil && UUID(uuidString: $0.id) == uuid) } }
    }

    /// The newest design for a widget of `size`.
    public func newest(fitting size: SpecFamily) -> SavedDesign? {
        one("newest-" + size.rawValue) { $0.first { $0.spec.fits(in: size) } }
    }

    /// Designs that fit a widget of `size` (same size or smaller), newest first.
    public func designs(fitting size: SpecFamily) -> [SavedDesign] {
        designs().filter { $0.spec.fits(in: size) }
    }

    /// Inserts or replaces by id, stamping `updated`. `limit` is the most designs a new one may bring the list to
    /// (nil = no limit); replacing a saved design never counts, even over the limit.
    @discardableResult
    public func save(_ design: SavedDesign, limit: Int? = nil, now: Date = .now) throws -> SavedDesign {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        var design = design
        design.updated = now
        let saved = try editableDesigns()
        var all = saved.filter { $0.id != design.id }
        if let limit, all.count == saved.count, all.count >= limit { throw LimitError.designLimit }
        all.insert(design, at: 0)
        try write(all)
        return design
    }

    /// Adds several received designs as one step: all of them or none (ADR-048). `limit` as in `save`.
    @discardableResult
    public func add(_ items: [(design: SavedDesign, image: Data?)], limit: Int? = nil, now: Date = .now) throws -> [SavedDesign] {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let saved = try editableDesigns()
        if let limit, !items.isEmpty, saved.count + items.count > limit { throw LimitError.designLimit }
        var added: [SavedDesign] = []
        do {
            for item in items {
                var design = item.design
                design.linkedStateID = nil
                // Never lands on a design that is already here.
                if (saved + added).contains(where: { $0.id == design.id }) { design.id = UUID().uuidString }
                design.updated = now
                design.imageFile = nil
                if let image = item.image, design.imageLayer != nil {
                    let isPNG = image.starts(with: [0x89, 0x50, 0x4E, 0x47])
                    design.imageFile = try storeImageData(image, designID: design.id, fileExtension: isPNG ? "png" : "jpg")
                }
                added.append(design)
            }
            try write(added + saved)
        } catch {
            for file in added.compactMap(\.imageFile) { try? FileManager.default.removeItem(at: imagesFolder.appendingPathComponent(file)) }
            throw error
        }
        return added
    }

    public func rename(id: String, to name: String, now: Date = .now) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard var design = design(id: id) else { return }
        design.name = name
        try save(design, now: now)
    }

    /// A copy with a new id and name, including a copy of the photo.
    @discardableResult
    public func duplicate(id: String, name: String, linked: Bool = false, limit: Int? = nil, now: Date = .now) throws -> SavedDesign? {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard let original = design(id: id) else { return nil }
        if let limit, try editableDesigns().count >= limit { throw LimitError.designLimit }
        var copy = original
        copy.id = UUID().uuidString
        copy.linkedStateID = linked && original.spec.state?.isEmpty == false ? original.stateScope : nil
        // What was taken out belongs to the days it counted.
        if copy.linkedStateID == nil { copy.shelf = nil }
        copy.name = name
        copy.created = now
        if let file = original.imageFile, let data = try? Data(contentsOf: imagesFolder.appendingPathComponent(file)) {
            copy.imageFile = try storeImageData(data, designID: copy.id, fileExtension: (file as NSString).pathExtension)
        }
        return try save(copy, limit: limit, now: now)
    }

    /// The bytes of a photo, kept while a delete can still be undone.
    public func imageData(named file: String) -> Data? {
        try? Data(contentsOf: imagesFolder.appendingPathComponent(file))
    }

    // MARK: Bin (ADR-036)

    public struct BinEntry: Codable, Sendable, Equatable, Identifiable {
        public var design: SavedDesign
        public var deleted: Date
        /// How many designs there were before this delete (ADR-048); nil in bins from before Pro.
        public var activeBefore: Int?
        public var id: String { design.id }
    }

    public static let binDays = 30

    /// Deleted designs, newest deletion first; entries older than `binDays` are dropped on read.
    public func bin(now: Date = .now) -> [BinEntry] {
        guard let data = try? Data(contentsOf: binURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entries = (try? decoder.decode([BinEntry].self, from: data)) ?? []
        let limit = now.addingTimeInterval(-Double(Self.binDays) * 86_400)
        return entries.filter { $0.deleted > limit }.sorted { $0.deleted > $1.deleted }
    }

    /// Moves a design from the bin back to the list, with its own dates. It may fill the list up to `limit`, or to as many designs as
    /// there were when it was deleted: getting back what one had always works, but deleting to make room
    /// and restoring isn't a way around the limit. A refused design stays in the bin.
    public func restoreFromBin(id: String, limit: Int? = nil, now: Date = .now) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let entries = bin(now: now)
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        let saved = try editableDesigns()
        if let limit, let before = entry.activeBefore, !saved.contains(where: { $0.id == id }), saved.count >= max(limit, before) {
            throw LimitError.designLimit
        }
        try write([entry.design] + saved.filter { $0.id != id })
        try writeBin(entries.filter { $0.id != id })
        try? FileManager.default.removeItem(at: deletedMark)
    }

    /// Deletes for good (one design, or all with `nil`), with the photos.
    public func removeFromBin(id: String?, now: Date = .now) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        try writeBin(id.map { id in bin(now: now).filter { $0.id != id } } ?? [])
        removeUnusedImages()
    }

    private func writeBin(_ entries: [BinEntry]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try FileProtection.write(try encoder.encode(entries), to: binURL)
    }

    private var deletedMark: URL { folder.appendingPathComponent("deleted") }

    /// A design was deleted, so a widget with nothing to show says so instead of looking empty.
    public var hasDeletedDesign: Bool { FileManager.default.fileExists(atPath: deletedMark.path) }

    /// Removes the design from the list into the bin (ADR-036); its photo stays until the bin lets go.
    public func delete(id: String, now: Date = .now) throws {
        try delete(ids: [id], now: now)
    }

    /// Preserve photos in the bin. Write the recoverable copy before removing
    /// any active records, even when the filesystem runs out of space.
    public func delete(ids: Set<String>, now: Date = .now) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard !ids.isEmpty else { return }
        let all = try editableDesigns()
        let removed = all.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return }
        let previous = bin(now: now)
        let moved = Set(removed.map(\.id))
        try writeBin(removed.map { BinEntry(design: $0, deleted: now, activeBefore: all.count) } + previous.filter { !moved.contains($0.id) })
        do {
            try write(all.filter { !moved.contains($0.id) })
        } catch {
            try? writeBin(previous)
            throw error
        }
        removeUnusedImages()
        try? FileProtection.write(Data(), to: deletedMark)
    }

    private func write(_ designs: [SavedDesign]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try FileProtection.write(try encoder.encode(designs), to: designsURL)
        try? FileManager.default.removeItem(at: keptFolder)
    }

    // MARK: This device's library (ADR-048)

    private struct Library: Codable {
        var id = UUID().uuidString
        /// Libraries of other devices whose backup was restored here.
        var adopted: [String] = []
    }

    private var libraryURL: URL { folder.appendingPathComponent("library-id.json") }

    private func library() -> Library {
        if let data = try? Data(contentsOf: libraryURL), let library = try? JSONDecoder().decode(Library.self, from: data) { return library }
        let library = Library()
        try? FileProtection.write((try? JSONEncoder().encode(library)) ?? Data(), to: libraryURL)
        return library
    }

    /// Written into backups, so a backup is recognized on the device (or its replacement) it belongs to.
    public var libraryID: String {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        return library().id
    }

    /// Whether a backup is the user's own data coming back, which no limit applies to: it was made here, or restored
    /// here before, or it holds a design that is here or in the bin, or nothing is saved yet, or it is the first backup this
    /// install restores (a new phone). Any other backup is an ordinary import of several designs.
    public func isRecovery(library id: String?, designs restored: [SavedDesign]) -> Bool {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let mine = library()
        if let id, id == mine.id || mine.adopted.contains(id) { return true }
        guard !mine.adopted.isEmpty, !designs().isEmpty else { return true }
        let known = Set((designs() + bin().map(\.design)).map { DesignSharing.identity($0, image: nil) })
        return restored.contains { known.contains(DesignSharing.identity($0, image: nil)) }
    }

    /// Remembers a restored backup's library.
    public func adopt(library id: String?) {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        var mine = library()
        let key = id ?? "before-pro"
        guard key != mine.id, !mine.adopted.contains(key), let data = { mine.adopted.append(key); return try? JSONEncoder().encode(mine) }() else { return }
        try? FileProtection.write(data, to: libraryURL)
    }

    // MARK: Images

    /// Stores an already processed photo for a design (PNG keeps halftone dots sharp, JPEG else)
    /// and returns the file name to put in `SavedDesign.imageFile`.
    public func storeImage(_ image: CGImage, designID: String, lossless: Bool) throws -> String {
        guard let data = Self.encode(image, lossless: lossless) else { throw CocoaError(.fileWriteUnknown) }
        return try storeImageData(data, designID: designID, fileExtension: lossless ? "png" : "jpg")
    }

    public func storeImageData(_ data: Data, designID: String, fileExtension: String) throws -> String {
        // A fresh name per save, so a widget never shows a half-written file.
        let name = "\(designID)-\(UUID().uuidString.prefix(8)).\(fileExtension)"
        try FileProtection.write(data, to: imagesFolder.appendingPathComponent(name))
        return name
    }

    public func image(named file: String) -> CGImage? {
        let url = imagesFolder.appendingPathComponent(file)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Deletes photos no design (or binned design) refers to (after edits replace a photo).
    public func removeUnusedImages() {
        guard let intact = try? editableDesigns() else { return }
        let used = Set(intact.compactMap(\.imageFile) + bin().compactMap(\.design.imageFile))
        let files = (try? FileManager.default.contentsOfDirectory(atPath: imagesFolder.path)) ?? []
        for file in files where !used.contains(file) {
            try? FileManager.default.removeItem(at: imagesFolder.appendingPathComponent(file))
        }
    }

    // MARK: Photo stash (ADR-036)

    public static let stashLimit = 24

    /// Keeps a copy of a photo the user picked, for reuse in other designs (newest first, at most `stashLimit`).
    public func stash(_ data: Data, fileExtension: String = "jpg", now: Date = .now) throws {
        let name = "\(Int(now.timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(6)).\(fileExtension)"
        try FileProtection.write(data, to: stashFolder.appendingPathComponent(name))
        for old in stashedPhotos().dropFirst(Self.stashLimit) { removeFromStash(old) }
    }

    /// Stashed photo names, newest first.
    public func stashedPhotos() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: stashFolder.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted { (Int($0.prefix { $0 != "-" }) ?? 0) > (Int($1.prefix { $0 != "-" }) ?? 0) }
    }

    public func stashedPhoto(_ name: String) -> Data? {
        try? Data(contentsOf: stashFolder.appendingPathComponent(name))
    }

    public func removeFromStash(_ name: String) {
        try? FileManager.default.removeItem(at: stashFolder.appendingPathComponent(name))
    }

    static func encode(_ image: CGImage, lossless: Bool) -> Data? {
        let data = NSMutableData()
        let type = (lossless ? UTType.png : UTType.jpeg).identifier as CFString
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil) else { return nil }
        let options: [CFString: Any] = lossless ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.85]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
