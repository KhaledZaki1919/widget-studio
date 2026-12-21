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

    /// Designs that fit a widget of `size` (same size or smaller), newest first.
    public func designs(fitting size: SpecFamily) -> [SavedDesign] {
        designs().filter { $0.spec.fits(in: size) }
    }

    /// Inserts or replaces by id, stamping `updated`.
    @discardableResult
    public func save(_ design: SavedDesign, now: Date = .now) throws -> SavedDesign {
        var design = design
        design.updated = now
        var all = try editableDesigns().filter { $0.id != design.id }
        all.insert(design, at: 0)
        try write(all)
        return design
    }

    public func rename(id: String, to name: String, now: Date = .now) throws {
        guard var design = design(id: id) else { return }
        design.name = name
        try save(design, now: now)
    }

    /// A copy with a new id and name, including a copy of the photo.
    @discardableResult
    public func duplicate(id: String, name: String, now: Date = .now) throws -> SavedDesign? {
        guard let original = design(id: id) else { return nil }
        var copy = original
        copy.id = UUID().uuidString
        copy.name = name
        copy.created = now
        if let file = original.imageFile, let data = try? Data(contentsOf: imagesFolder.appendingPathComponent(file)) {
            copy.imageFile = try storeImageData(data, designID: copy.id, fileExtension: (file as NSString).pathExtension)
        }
        return try save(copy, now: now)
    }

    /// The bytes of a photo, kept while a delete can still be undone.
    public func imageData(named file: String) -> Data? {
        try? Data(contentsOf: imagesFolder.appendingPathComponent(file))
    }

    /// Puts a deleted design back, with its photo (Undo, ADR-028).
    public func restore(_ design: SavedDesign, image: Data?) throws {
        if let file = design.imageFile, let image { try FileProtection.write(image, to: imagesFolder.appendingPathComponent(file)) }
        var all = try editableDesigns().filter { $0.id != design.id }
        all.append(design)
        try write(all)
        try writeBin(bin().filter { $0.design.id != design.id })
        try? FileManager.default.removeItem(at: deletedMark)
    }

    // MARK: Bin (ADR-036)

    public struct BinEntry: Codable, Sendable, Equatable, Identifiable {
        public var design: SavedDesign
        public var deleted: Date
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

    /// Moves a design from the bin back to the list.
    public func restoreFromBin(id: String, now: Date = .now) throws {
        guard let entry = bin(now: now).first(where: { $0.id == id }) else { return }
        try writeBin(bin(now: now).filter { $0.id != id })
        try save(entry.design, now: now)
    }

    /// Deletes for good (one design, or all with `nil`), with the photos.
    public func removeFromBin(id: String?, now: Date = .now) throws {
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
        guard !ids.isEmpty else { return }
        let all = try editableDesigns()
        let removed = all.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return }
        let previous = bin(now: now)
        let moved = Set(removed.map(\.id))
        try writeBin(removed.map { BinEntry(design: $0, deleted: now) } + previous.filter { !moved.contains($0.id) })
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
