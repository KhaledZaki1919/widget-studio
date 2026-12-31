import Compression
import CryptoKit
import Foundation

/// ADR-036: designs leave and enter the app as one portable JSON format, the same on iOS and
/// Android (`DesignSharing.kt`):
/// - a **design file** (`.widgetstudio`): `{"format": "widgetstudio.design", "version": 1, "name",
///   "templateID", "spec", "fieldValues", "theme", "colors", "clockFormat", "image"}` with the
///   processed photo as base64 (optional);
/// - a **backup** (`.wsbackup`): `{"format": "widgetstudio.backup", "version": 1, "designs": [design…]}`;
/// - a **QR code**: `WS1:` + base64url of the raw-DEFLATE design JSON without the photo.
/// Imports always get a new id, so nothing on the device is overwritten, and are validated
/// like any spec before they're saved.
public enum DesignSharing {
    public static let designFormat = "widgetstudio.design"
    public static let backupFormat = "widgetstudio.backup"
    public static let qrPrefix = "WS1:"
    /// What a QR code holds comfortably (binary mode, error correction M, ~2,300 bytes).
    public static let qrLimit = 2_200

    public struct Package: Codable, Sendable, Equatable {
        public var format: String
        public var version: Int
        public var name: String
        public var templateID: String
        public var spec: WidgetSpec
        public var fieldValues: [String: LocalizedText]?
        public var theme: SpecTheme?
        public var colors: [String: String]?
        public var clockFormat: ClockFormat?
        /// ADR-068, iOS: how often it asks for new data.
        public var refresh: RefreshMode?
        /// The processed photo, base64.
        public var image: String?
        /// ADR-042, iOS: layouts of the other screens, and logo pictures by field key.
        public var parked: [String: WidgetSpec]?
        public var logos: [String: Data]?
    }

    struct Backup: Codable {
        var format: String
        var version: Int
        /// ADR-048: the library a full backup belongs to, or `"share"` for designs sent together. Older apps ignore both.
        var library: String?
        var purpose: String?
        var designs: [Package]
    }

    /// Where received designs come from: what may be restored without a limit is only one's own backup.
    public enum Origin: Sendable, Equatable {
        case design
        case bundle
        case backup(library: String?)
    }

    public enum ImportError: Error, Equatable {
        case notWidgetStudio, newerVersion, invalid(String), tooBigForQR
        /// A Widget Studio code or file that is cut off or changed.
        case damaged
        /// Expands past what a design can be.
        case tooLarge
        /// A `WS2` code made from another revision of a bundled template.
        case otherTemplate
        /// Some codes of a design in several parts are missing (ADR-050).
        case incomplete
    }

    // MARK: Received files

    /// What `BackupView` and `ShareDesignView` write; declared in `project.yml`, so tapping one opens the app.
    public static let designExtension = "widgetstudio"
    public static let backupExtension = "wsbackup"
    /// A backup carries photos, so it may be bigger than an AI import.
    public static let maxFileBytes = 200_000_000

    /// Whether these bytes are a design file or a backup, whatever a chat app renamed them to.
    public static func recognizes(_ data: Data) -> Bool {
        struct Header: Decodable { let format: String }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { return false }
        return [designFormat, backupFormat].contains(header.format)
    }

    /// The same for two copies of one design: everything but the id and the dates (ADR-047), so
    /// restoring a backup twice adds nothing the second time.
    public static func identity(_ design: SavedDesign, image: Data?) -> String {
        let hash = SHA256.hash(data: image ?? Data()).map { String(format: "%02x", $0) }.joined()
        return String(decoding: encode(design, image: nil), as: UTF8.self) + hash
    }

    /// The same design whatever carried it (QR or file), whatever it is called and whether its pictures came along:
    /// everything a share keeps (ADR-048).
    public static func fingerprint(_ design: SavedDesign) -> String {
        var plain = ShareSanitizer.sanitize(design, hasPhoto: false).design
        plain.name = ""
        plain.templateID = ""
        plain.logos = nil
        plain.spec.id = ""
        plain.parked = plain.parked?.mapValues { spec in
            var spec = spec
            spec.id = ""
            return spec
        }
        return SHA256.hash(data: encode(plain, image: nil)).map { String(format: "%02x", $0) }.joined()
    }

    /// One line, no control characters, at most a name's length.
    static func cleanName(_ name: String) -> String {
        let line = name.components(separatedBy: .controlCharacters).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? "Widget" : String(line.prefix(SavedDesign.maxNameLength))
    }

    // MARK: One design

    public static func package(_ design: SavedDesign, image: Data?) -> Package {
        Package(format: designFormat, version: 1, name: design.name, templateID: design.templateID, spec: design.spec,
                fieldValues: design.fieldValues.isEmpty ? nil : design.fieldValues, theme: design.theme,
                colors: design.colors.isEmpty ? nil : design.colors, clockFormat: design.clockFormat, refresh: design.refresh,
                image: image?.base64EncodedString(), parked: design.parked, logos: design.logos)
    }

    public static func encode(_ design: SavedDesign, image: Data?) -> Data {
        (try? encoder.encode(package(design, image: image))) ?? Data()
    }

    /// A design (new id) and its photo bytes from a design file.
    public static func decode(_ data: Data, now: Date = .now) throws -> (SavedDesign, Data?) {
        guard let package = try? JSONDecoder().decode(Package.self, from: data) else { throw ImportError.notWidgetStudio }
        return try design(from: package, now: now)
    }

    static func design(from package: Package, now: Date) throws -> (SavedDesign, Data?) {
        guard package.format == designFormat else { throw ImportError.notWidgetStudio }
        guard package.version <= 1 else { throw ImportError.newerVersion }
        if case .failure(let failure) = SpecValidator().validate(package.spec) {
            throw ImportError.invalid(failure.issues.first.map { "\($0.path): \($0.message)" } ?? "invalid spec")
        }
        var design = SavedDesign(name: cleanName(package.name), template: package.spec,
                                 fieldValues: package.fieldValues ?? [:], theme: package.theme, colors: package.colors ?? [:], now: now)
        design.templateID = package.templateID
        design.clockFormat = package.clockFormat
        design.refresh = package.refresh
        let parked = (package.parked ?? [:]).filter { key, spec in
            key == (spec.family.isLockScreen ? spec.family.rawValue : SavedDesign.homeKey) && (try? SpecValidator().validate(spec).get()) != nil
        }
        design.parked = parked.isEmpty ? nil : parked
        design.logos = package.logos?.filter { $0.value.count < 400_000 && SavedDesign.picture($0.value) != nil }
        return (design, package.image.flatMap { Data(base64Encoded: $0) })
    }

    // MARK: QR

    /// The QR text for a design (without its photo), or `tooBigForQR`.
    public static func qrText(_ design: SavedDesign) throws -> String {
        let text = try designText(design)
        guard text.utf8.count <= qrLimit else { throw ImportError.tooBigForQR }
        return text
    }

    /// The same text whatever its length, for a design in several codes.
    static func designText(_ design: SavedDesign) throws -> String {
        // Every layout, without pictures (ADR-048; before, the other screen's layouts were left out).
        var bare = design
        bare.logos = nil
        let json = encode(bare, image: nil)
        guard let compressed = try? (json as NSData).compressed(using: .zlib) as Data else { throw ImportError.tooBigForQR }
        return qrPrefix + base64URL(compressed)
    }

    public static func decodeQR(_ text: String, now: Date = .now) throws -> (SavedDesign, Data?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(qrPrefix) else { throw ImportError.notWidgetStudio }
        let json = try inflate(String(trimmed.dropFirst(qrPrefix.count)))
        do { return try decode(json, now: now) } catch ImportError.notWidgetStudio { throw ImportError.damaged }
    }

    /// No design is bigger; a code that expands further is refused before it fills the memory.
    static let maxQRBytes = 1_000_000

    /// The raw-DEFLATE JSON of a code, never more than `maxQRBytes`.
    static func inflate(_ text: String) throws -> Data {
        guard text.utf8.count <= 16_384, let compressed = fromBase64URL(text), !compressed.isEmpty else { throw ImportError.damaged }
        var output = [UInt8](repeating: 0, count: maxQRBytes + 1)
        let count = [UInt8](compressed).withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { target -> Int in
                guard let from = source.baseAddress, let into = target.baseAddress else { return 0 }
                return compression_decode_buffer(into, target.count, from, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard count <= maxQRBytes else { throw ImportError.tooLarge }
        guard count > 0 else { throw ImportError.damaged }
        return Data(output[0..<count])
    }

    // MARK: Backup

    /// `library`: the user's whole library, kept private; nil: designs sent to someone.
    public static func backup(_ designs: [SavedDesign], library: String? = nil, image: (SavedDesign) -> Data?) -> Data {
        let backup = Backup(format: backupFormat, version: 1, library: library, purpose: library == nil ? "share" : nil, designs: designs.map { package($0, image: image($0)) })
        return (try? encoder.encode(backup)) ?? Data()
    }

    /// Every design of a backup (or the one design of a design file), each with a new id. Designs that
    /// fail validation are skipped and counted.
    public static func restore(_ data: Data, now: Date = .now) throws -> (designs: [(SavedDesign, Data?)], skipped: Int, origin: Origin) {
        if let backup = try? JSONDecoder().decode(Backup.self, from: data), backup.format == backupFormat {
            guard backup.version <= 1 else { throw ImportError.newerVersion }
            var designs: [(SavedDesign, Data?)] = []
            var skipped = 0
            for (index, package) in backup.designs.enumerated() {
                // Spread the dates so the backup's order survives "newest first".
                if let restored = try? design(from: package, now: now.addingTimeInterval(-Double(index))) {
                    designs.append(restored)
                } else {
                    skipped += 1
                }
            }
            return (designs, skipped, backup.purpose == "share" ? .bundle : .backup(library: backup.library))
        }
        return ([try decode(data, now: now)], 0, .design)
    }

    // MARK: Helpers

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func fromBase64URL(_ text: String) -> Data? {
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        return Data(base64Encoded: base64)
    }
}
