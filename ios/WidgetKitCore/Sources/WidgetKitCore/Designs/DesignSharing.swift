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
        /// The processed photo, base64.
        public var image: String?
        /// ADR-042, iOS: layouts of the other screens, and logo pictures by field key.
        public var parked: [String: WidgetSpec]?
        public var logos: [String: Data]?
    }

    struct Backup: Codable {
        var format: String
        var version: Int
        var designs: [Package]
    }

    public enum ImportError: Error, Equatable {
        case notWidgetStudio, newerVersion, invalid(String), tooBigForQR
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

    // MARK: One design

    public static func package(_ design: SavedDesign, image: Data?) -> Package {
        Package(format: designFormat, version: 1, name: design.name, templateID: design.templateID, spec: design.spec,
                fieldValues: design.fieldValues.isEmpty ? nil : design.fieldValues, theme: design.theme,
                colors: design.colors.isEmpty ? nil : design.colors, clockFormat: design.clockFormat,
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
        var design = SavedDesign(name: String(package.name.prefix(SavedDesign.maxNameLength)), template: package.spec,
                                 fieldValues: package.fieldValues ?? [:], theme: package.theme, colors: package.colors ?? [:], now: now)
        design.templateID = package.templateID
        design.clockFormat = package.clockFormat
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
        // Only the layout in use, without pictures.
        var bare = design
        bare.parked = nil
        bare.logos = nil
        let json = encode(bare, image: nil)
        guard let compressed = try? (json as NSData).compressed(using: .zlib) as Data else { throw ImportError.tooBigForQR }
        let text = qrPrefix + base64URL(compressed)
        guard text.utf8.count <= qrLimit else { throw ImportError.tooBigForQR }
        return text
    }

    public static func decodeQR(_ text: String, now: Date = .now) throws -> (SavedDesign, Data?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(qrPrefix), let compressed = fromBase64URL(String(trimmed.dropFirst(qrPrefix.count))),
              let json = try? (compressed as NSData).decompressed(using: .zlib) as Data else { throw ImportError.notWidgetStudio }
        return try decode(json, now: now)
    }

    // MARK: Backup

    public static func backup(_ designs: [SavedDesign], image: (SavedDesign) -> Data?) -> Data {
        let backup = Backup(format: backupFormat, version: 1, designs: designs.map { package($0, image: image($0)) })
        return (try? encoder.encode(backup)) ?? Data()
    }

    /// Every design of a backup (or the one design of a design file), each with a new id. Designs that
    /// fail validation are skipped and counted.
    public static func restore(_ data: Data, now: Date = .now) throws -> (designs: [(SavedDesign, Data?)], skipped: Int) {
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
            return (designs, skipped)
        }
        return ([try decode(data, now: now)], 0)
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
