import CryptoKit
import Foundation

/// What a Widget Studio QR code can hold (ADR-048). Whichever is used, nothing is uploaded and the
/// code never holds a link:
/// - `WS1:` the whole design (iOS and Android, unchanged since ADR-036);
/// - `WS2:` a bundled template by id and exact revision, plus everything the user set. For a template with the
///   user's texts and colors whose layers were not edited, when the whole design doesn't fit;
/// - `WSP1:` one part of a whole design that is too big for one code; the codes of one picture make a `WS1` text
///   together (ADR-050);
/// - `WSF1:` the name, size and SHA-256 of the design file sent with it. The recipient picks that file. The digest
///   shows the file is the one meant, not who made it.
public enum WidgetQR {
    public static let templatePrefix = "WS2:"
    public static let filePrefix = "WSF1:"
    /// `WSP1:<number>/<count>:<digest>:<part>`.
    public static let partPrefix = "WSP1:"
    /// Small enough that a chat app's 1,600-pixel copy of a picture with several codes still reads.
    static let partLength = 1_100
    static let maxParts = 12

    public enum Mode: String, Sendable { case design, template, parts, file }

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
        /// What the codes say together.
        public let text: String
        public let mode: Mode
        /// The codes to draw; one, except for `parts`.
        public let codes: [String]

        init(text: String, mode: Mode, codes: [String]? = nil) {
            self.text = text
            self.mode = mode
            self.codes = codes ?? [text]
        }
    }

    /// What a picture or the camera gave.
    public struct Found: Sendable {
        public struct Item: Sendable {
            public let design: SavedDesign
            public let image: Data?
        }
        public var items: [Item] = []
        public var file: FileReference?
        /// Why nothing usable was found, for the last code that failed.
        public var error: DesignSharing.ImportError?
        public var hasCodes = false
    }

    public static func isWidgetStudio(_ text: String) -> Bool {
        [DesignSharing.qrPrefix, templatePrefix, partPrefix, filePrefix].contains { text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix($0) }
    }

    // MARK: Writing

    /// The best code for a sanitized design: whole, else as a template, else in several codes, else a reference to
    /// `file`. Every layout counts: a design is never cut down to fit. `usesParts` is off when the finished picture
    /// with several codes couldn't be read.
    public static func payload(for design: SavedDesign, file: Data, usesParts: Bool = true) throws -> Payload {
        var bare = design
        bare.logos = nil
        if let text = try? DesignSharing.qrText(bare) { return Payload(text: text, mode: .design) }
        if let reference = templateReference(for: bare),
           let text = try? encode(reference, prefix: templatePrefix), text.utf8.count <= DesignSharing.qrLimit {
            return Payload(text: text, mode: .template)
        }
        if usesParts, let text = try? DesignSharing.designText(bare), let codes = parts(of: text) {
            return Payload(text: text, mode: .parts, codes: codes)
        }
        return Payload(text: try encode(FileReference(name: design.name, file: file), prefix: filePrefix), mode: .file)
    }

    /// A text cut into even parts, each naming its place and the whole it belongs to; nil when it needs too many.
    static func parts(of text: String) -> [String]? {
        let characters = Array(text)
        let count = (characters.count + partLength - 1) / partLength
        guard (1...maxParts).contains(count) else { return nil }
        let size = (characters.count + count - 1) / count
        let digest = FileReference.digest(Data(text.utf8)).prefix(12)
        return (0..<count).map { index in
            partPrefix + "\(index + 1)/\(count):\(digest):" + String(characters[(index * size)..<min((index + 1) * size, characters.count)])
        }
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

    private struct Part {
        let number: Int
        let count: Int
        let digest: String
        let text: String

        init?(_ code: String) {
            let fields = code.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", maxSplits: 3).map(String.init)
            guard fields.count == 4, fields[0] + ":" == WidgetQR.partPrefix else { return nil }
            let place = fields[1].split(separator: "/").compactMap { Int($0) }
            guard place.count == 2, (1...WidgetQR.maxParts).contains(place[1]), (1...place[1]).contains(place[0]) else { return nil }
            (number, count, digest, text) = (place[0], place[1], fields[2], fields[3])
        }
    }

    /// Codes with every complete set of parts put together, and how far the first incomplete set is.
    public static func joined(_ codes: [String]) -> (texts: [String], missing: (found: Int, count: Int)?) {
        var texts = codes.filter { Part($0) == nil }
        var missing: (found: Int, count: Int)?
        let sets = Dictionary(grouping: codes.compactMap(Part.init)) { "\($0.digest)/\($0.count)" }
        for (_, set) in sets.sorted(by: { $0.key < $1.key }) {
            let byNumber = Dictionary(set.map { ($0.number, $0) }) { first, _ in first }
            guard let count = set.first?.count, let digest = set.first?.digest else { continue }
            let text = (1...count).compactMap { byNumber[$0]?.text }.joined()
            if byNumber.count == count, FileReference.digest(Data(text.utf8)).hasPrefix(digest) {
                texts.append(text)
            } else if missing == nil {
                missing = (byNumber.count, count)
            }
        }
        return (texts, missing)
    }

    /// Everything in a set of codes. Codes of other apps are ignored, never opened.
    public static func read(codes: [String]) -> Found {
        var found = Found(hasCodes: !codes.isEmpty)
        let (texts, missing) = joined(codes)
        if missing != nil { found.error = .incomplete }
        for text in texts.prefix(8) where isWidgetStudio(text) {
            do {
                switch try read(text) {
                case .design(let design): found.items.append(.init(design: design, image: nil))
                case .file(let reference): found.file = reference
                }
            } catch {
                found.error = error as? DesignSharing.ImportError ?? .damaged
            }
        }
        return found
    }

    /// Everything in a picture: the design stored inside it, else the codes drawn on it. Nil when it isn't a picture.
    public static func read(picture data: Data) -> Found? {
        if let file = DesignPicture.file(in: data), let (design, image) = try? DesignSharing.decode(file) {
            return Found(items: [.init(design: design, image: image)], hasCodes: true)
        }
        guard let image = QRCodeImage.upright(data) else { return nil }
        return read(codes: QRCodeImage.readAll(image))
    }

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
