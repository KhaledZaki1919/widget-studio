import CryptoKit
import Foundation

/// The three things a Widget Studio QR code can hold (ADR-048). Whichever is used, nothing is uploaded and the
/// code never holds a link:
/// - `WS1:` the whole design (iOS and Android, unchanged since ADR-036);
/// - `WS2:` a bundled template by id and exact revision, plus everything the user set. For a template with the
///   user's texts and colors whose layers were not edited, when the whole design doesn't fit;
/// - `WSF1:` the name, size and SHA-256 of the design file sent with it. The recipient picks that file. The digest
///   shows the file is the one meant, not who made it.
public enum WidgetQR {
    public static let templatePrefix = "WS2:"
    public static let filePrefix = "WSF1:"

    public enum Mode: String, Sendable { case design, template, file }

    public struct FileReference: Codable, Sendable, Equatable {
        public let name: String
        public let bytes: Int
        public let sha256: String

        public init(name: String, file: Data) {
            self.name = String(name.prefix(SavedDesign.maxNameLength))
            bytes = file.count
            sha256 = Self.digest(file)
        }

        public func matches(_ file: Data) -> Bool { file.count == bytes && Self.digest(file) == sha256 }

        static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    }

    struct TemplateReference: Codable, Equatable {
        static let formatName = "widgetstudio.template"
        var format = Self.formatName
        var version = 1
        var name: String
        var templateID: String
        /// SHA-256 of the bundled file: another revision is refused, never swapped in.
        var revision: String
        var family: SpecFamily
        var fieldValues: [String: LocalizedText]?
        var theme: SpecTheme?
        var colors: [String: String]?
        var clockFormat: ClockFormat?
    }

    public enum Scanned: Sendable {
        case design(SavedDesign)
        case file(FileReference)
    }

    public struct Payload: Sendable, Equatable {
        public let text: String
        public let mode: Mode
    }

    public static func isWidgetStudio(_ text: String) -> Bool {
        [DesignSharing.qrPrefix, templatePrefix, filePrefix].contains { text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix($0) }
    }

    // MARK: Writing

    /// The best code for a sanitized design: whole, else as a template, else a reference to `file`. Every layout
    /// counts: a design is never cut down to fit.
    public static func payload(for design: SavedDesign, file: Data) throws -> Payload {
        var bare = design
        bare.logos = nil
        if let text = try? DesignSharing.qrText(bare) { return Payload(text: text, mode: .design) }
        if let reference = templateReference(for: bare),
           let text = try? encode(reference, prefix: templatePrefix), text.utf8.count <= DesignSharing.qrLimit {
            return Payload(text: text, mode: .template)
        }
        return Payload(text: try encode(FileReference(name: design.name, file: file), prefix: filePrefix), mode: .file)
    }

    static func templateReference(for design: SavedDesign) -> TemplateReference? {
        guard design.parked == nil, let template = TemplateLibrary.template(id: design.templateID),
              template.promoting(design.spec.family) == design.spec, let revision = revision(of: design.templateID) else { return nil }
        return TemplateReference(name: design.name, templateID: design.templateID, revision: revision, family: design.spec.family,
                                 fieldValues: design.fieldValues.isEmpty ? nil : design.fieldValues, theme: design.theme,
                                 colors: design.colors.isEmpty ? nil : design.colors, clockFormat: design.clockFormat)
    }

    static func revision(of id: String) -> String? {
        TemplateLibrary.url(id: id).flatMap { try? Data(contentsOf: $0) }.map { String(FileReference.digest($0).prefix(24)) }
    }

    private static func encode(_ value: some Encodable, prefix: String) throws -> String {
        let compressed = try (DesignSharing.encoder.encode(value) as NSData).compressed(using: .zlib) as Data
        return prefix + DesignSharing.base64URL(compressed)
    }

    // MARK: Reading

    public static func read(_ text: String, now: Date = .now) throws -> Scanned {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isWidgetStudio(text) else { throw DesignSharing.ImportError.notWidgetStudio }
        if text.hasPrefix(DesignSharing.qrPrefix) { return .design(try DesignSharing.decodeQR(text, now: now).0) }
        let isFile = text.hasPrefix(filePrefix)
        let json = try DesignSharing.inflate(String(text.dropFirst(isFile ? filePrefix.count : templatePrefix.count)))
        if isFile {
            guard let reference = try? JSONDecoder().decode(FileReference.self, from: json), reference.sha256.count == 64,
                  (1...DesignSharing.maxFileBytes).contains(reference.bytes) else { throw DesignSharing.ImportError.damaged }
            return .file(reference)
        }
        guard let reference = try? JSONDecoder().decode(TemplateReference.self, from: json),
              reference.format == TemplateReference.formatName else { throw DesignSharing.ImportError.damaged }
        guard reference.version <= 1 else { throw DesignSharing.ImportError.newerVersion }
        guard let template = TemplateLibrary.template(id: reference.templateID), revision(of: reference.templateID) == reference.revision,
              template.family.isLockScreen == reference.family.isLockScreen else { throw DesignSharing.ImportError.otherTemplate }
        var design = SavedDesign(name: DesignSharing.cleanName(reference.name), template: template.promoting(reference.family),
                                 fieldValues: (reference.fieldValues ?? [:]).filter { template.field($0.key) != nil }, theme: reference.theme,
                                 colors: reference.colors ?? [:], now: now)
        design.clockFormat = reference.clockFormat
        guard DesignEditing.validate(design).isEmpty else { throw DesignSharing.ImportError.damaged }
        return .design(design)
    }
}
