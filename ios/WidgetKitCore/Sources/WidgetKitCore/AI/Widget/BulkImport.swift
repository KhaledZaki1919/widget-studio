import Compression
import Foundation

/// Many designs at once (ADR-027): files, a .zip, a folder, a JSON array or several objects pasted
/// together. Each one goes through the same pipeline as a single import (`ExternalAI`: fences,
/// validation, layout fix, auto-wire), and valid ones are saved straight to My widgets.
public enum BulkImport {
    public static let maxFiles = 200
    /// Uncompressed, over everything in one import.
    public static let maxTotalBytes = 20_000_000
    static let pictureExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "webp"]

    /// One candidate design: where it came from, and its text.
    public struct Source: Sendable, Equatable {
        public let name: String
        public let text: String

        public init(name: String, text: String) {
            self.name = name
            self.text = text
        }
    }

    public struct Failure: Sendable, Equatable, Identifiable {
        public let id = UUID()
        public let name: String
        public let error: ExternalAI.ImportError

        public static func == (left: Failure, right: Failure) -> Bool { left.name == right.name && left.error == right.error }

        public init(name: String, error: ExternalAI.ImportError) {
            self.name = name
            self.error = error
        }
    }

    public struct Added: Sendable, Equatable, Identifiable {
        public var id: String { design.id }
        public let design: SavedDesign
        /// The layout was repaired or the post-pass wired something.
        public let fixed: Bool
        public let needsEditing: Bool

        public init(design: SavedDesign, fixed: Bool = false, needsEditing: Bool = false) {
            self.design = design
            self.fixed = fixed
            self.needsEditing = needsEditing
        }
    }

    public struct Summary: Sendable, Equatable {
        public var added: [Added] = []
        public var failed: [Failure] = []
        /// Identical to a design already saved.
        public var duplicates: [String] = []
        /// The sources not tried, because the import was stopped.
        public var skipped: [String] = []

        public init() {}

        public var fixedCount: Int { added.filter(\.fixed).count }
    }

    public enum ZipError: Error, Equatable, Sendable {
        case notAZip, tooManyFiles, tooLarge, encrypted
    }

    // MARK: Splitting text

    /// The designs in one text: a single object, a JSON array, several objects in a row, or an
    /// object that wraps a list (`{"widgets": […]}`). Text around them and code fences are ignored.
    public static func split(_ text: String) -> [String] {
        guard text.utf8.count <= maxTotalBytes else { return [text] }
        let objects = topLevelObjects(text)
        guard objects.count == 1, let only = objects.first else { return objects.isEmpty ? [text] : objects }
        if let data = only.data(using: .utf8), case .object(let root)? = try? JSONDecoder().decode(JSONValue.self, from: data), root["layers"] == nil {
            for value in root.values {
                if case .array(let items) = value, !items.isEmpty {
                    // ADR-029: each widget keeps the reply's specVersion.
                    let nested = items.compactMap { item -> String? in
                        guard case .object(var widget) = item else { return nil }
                        if widget["specVersion"] == nil, let version = root["specVersion"] { widget["specVersion"] = version }
                        return JSONValue.object(widget).jsonString()
                    }
                    if !nested.isEmpty { return nested }
                }
            }
        }
        return objects
    }

    /// Every `{…}` that isn't inside another one, respecting strings and escapes.
    static func topLevelObjects(_ text: String) -> [String] {
        var objects: [String] = []
        var depth = 0
        var inString = false
        var escaped = false
        var start: String.UnicodeScalarView.Index?
        let scalars = text.unicodeScalars
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let scalar = scalars[index]
            if inString {
                if escaped { escaped = false } else if scalar == "\\" { escaped = true } else if scalar == "\"" { inString = false }
            } else if depth > 0, scalar == "\"" {
                inString = true
            } else if scalar == "{" {
                if depth == 0 { start = index }
                depth += 1
            } else if scalar == "}", depth > 0 {
                depth -= 1
                if depth == 0, let begin = start {
                    objects.append(String(scalars[begin...index]))
                    if objects.count > maxFiles { return objects }
                }
            }
            index = scalars.index(after: index)
        }
        return objects
    }

    // MARK: Files

    /// The `Source`s in one file's bytes: a zip by its signature, anything else as text.
    /// A bad file inside a zip is reported by name; the others still come in (ADR-047).
    public static func contents(data: Data, name: String) throws -> (sources: [Source], failed: [Failure]) {
        guard data.count <= maxTotalBytes else { throw ZipError.tooLarge }
        if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) || data.starts(with: [0x50, 0x4B, 0x05, 0x06]) {
            var result: [Source] = []
            let zip = try readZip(data)
            for entry in zip.entries {
                result += sources(text: entry.text, name: entry.name)
                guard result.count <= maxFiles else { throw ZipError.tooManyFiles }
            }
            guard !result.isEmpty || !zip.failed.isEmpty else { throw ExternalAI.ImportError.invalid("No JSON files in archive") }
            return (result, zip.failed)
        }
        return (sources(text: decoded(data), name: name), [])
    }

    public static func sources(text: String, name: String) -> [Source] {
        let parts = split(text)
        return parts.enumerated().map { index, part in
            Source(name: parts.count > 1 ? "\(name) #\(index + 1)" : name, text: part)
        }
    }

    /// Text in UTF-8 (with or without a BOM), or UTF-16 with a BOM.
    static func decoded(_ data: Data) -> String {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: data.dropFirst(3), as: UTF8.self) }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) ?? "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// What was read: AI designs still to check, and shared designs or backups (ADR-036) ready to add.
    public struct Loaded: Sendable {
        public var sources: [Source] = []
        public var failed: [Failure] = []
        public var shared: [Shared] = []
        /// Something came out of a .zip.
        public var hasArchive = false

        /// Only the user's own full backups were read, nothing else.
        public var isBackup: Bool {
            sources.isEmpty && !shared.isEmpty && shared.allSatisfy { if case .backup = $0.origin { true } else { false } }
        }

        public var libraries: [String?] {
            shared.reduce(into: []) { result, item in
                if case .backup(let library) = item.origin, !result.contains(library) { result.append(library) }
            }
        }
    }

    public struct Shared: Sendable {
        public let design: SavedDesign
        public let image: Data?
        public let origin: DesignSharing.Origin

        public init(design: SavedDesign, image: Data?, origin: DesignSharing.Origin = .design) {
            self.design = design
            self.image = image
            self.origin = origin
        }
    }

    /// Everything importable at `urls`: files, zips and folders (nested too), with limits.
    public static func load(urls: [URL]) -> Loaded {
        var shared: [Shared] = []
        var hasArchive = false
        var sources: [Source] = []
        var failed: [Failure] = []
        var total = 0
        var expanded = 0
        var overLimit = 0

        func read(_ url: URL, name: String) {
            guard sources.count + failed.count < maxFiles else {
                overLimit += 1
                return
            }
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize else {
                failed.append(Failure(name: name, error: .unreadable))
                return
            }
            let isShared = sharedExtensions.contains(url.pathExtension.lowercased())
            guard isShared ? size <= DesignSharing.maxFileBytes : size <= maxTotalBytes - total else {
                failed.append(Failure(name: name, error: .tooLarge))
                return
            }
            guard let handle = try? FileHandle(forReadingFrom: url) else {
                failed.append(Failure(name: name, error: .unreadable))
                return
            }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: size + 1) else {
                failed.append(Failure(name: name, error: .unreadable))
                return
            }
            if isShared || DesignSharing.recognizes(data) {
                do {
                    let restored = try DesignSharing.restore(data)
                    shared += restored.designs.map { Shared(design: $0.0, image: $0.1, origin: restored.origin) }
                    if restored.skipped > 0 {
                        failed.append(Failure(name: name, error: .invalid("\(restored.skipped) designs in this file aren't valid")))
                    }
                } catch DesignSharing.ImportError.newerVersion {
                    failed.append(Failure(name: name, error: .invalid("this file comes from a newer version of Widget Studio")))
                } catch {
                    failed.append(Failure(name: name, error: .invalid("this file isn't a Widget Studio design or backup")))
                }
                return
            }
            // A shared picture brings its design along (ADR-050).
            if pictureExtensions.contains(url.pathExtension.lowercased()) {
                let items = WidgetQR.read(picture: data)?.items ?? []
                shared += items.map { Shared(design: $0.design, image: $0.image) }
                if items.isEmpty { failed.append(Failure(name: name, error: .invalid("this picture holds no Widget Studio design"))) }
                return
            }
            total += data.count
            if total > maxTotalBytes {
                failed.append(Failure(name: name, error: .tooLarge))
                return
            }
            do {
                if data.starts(with: [0x50, 0x4B]) { hasArchive = true }
                let loaded = try contents(data: data, name: name)
                expanded += loaded.sources.reduce(0) { $0 + $1.text.utf8.count }
                guard expanded <= maxTotalBytes, sources.count + loaded.sources.count <= maxFiles else { throw ZipError.tooLarge }
                sources += loaded.sources
                failed += loaded.failed
            } catch let error as ExternalAI.ImportError {
                failed.append(Failure(name: name, error: error))
            } catch ZipError.tooLarge, ZipError.tooManyFiles {
                failed.append(Failure(name: name, error: .tooLarge))
            } catch {
                failed.append(Failure(name: name, error: .invalid("this zip can't be read: \(error)")))
            }
        }

        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
            if isFolder.boolValue {
                let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
                while let file = walker?.nextObject() as? URL {
                    guard (["json", "zip"] + sharedExtensions).contains(file.pathExtension.lowercased()) else { continue }
                    read(file, name: file.resolvingSymlinksInPath().path.replacingOccurrences(of: url.resolvingSymlinksInPath().path + "/", with: ""))
                }
            } else {
                read(url, name: url.lastPathComponent)
            }
        }
        if overLimit > 0 {
            failed.append(Failure(name: "+\(overLimit)", error: .invalid("over the limit of \(maxFiles) files in one import; import these separately")))
        }
        return Loaded(sources: sources, failed: failed, shared: shared, hasArchive: hasArchive)
    }

    private static let sharedExtensions = [DesignSharing.designExtension, DesignSharing.backupExtension]

    // MARK: Zip

    /// A safe name inside a zip: relative, no `..`, no backslashes or drive letters.
    public static func isSafe(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("/"), !name.contains("\\"), !name.contains(":") else { return false }
        return !name.split(separator: "/").contains("..")
    }

    /// The `.json` files in a zip, nested folders too. Other files are ignored. A damaged file, an unsafe
    /// path or a repeated name fails on its own; a broken archive or a limit fails the whole zip.
    public static func readZip(_ data: Data) throws -> (entries: [Source], failed: [Failure]) {
        guard data.count <= maxTotalBytes else { throw ZipError.tooLarge }
        let bytes = [UInt8](data)
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        // End of central directory: searched backward, past an optional comment.
        guard bytes.count >= 22 else { throw ZipError.notAZip }
        var end = bytes.count - 22
        let lowest = max(0, bytes.count - 22 - 65_535)
        while end >= lowest, !(bytes[end] == 0x50 && bytes[end + 1] == 0x4B && bytes[end + 2] == 0x05 && bytes[end + 3] == 0x06) { end -= 1 }
        guard end >= lowest else { throw ZipError.notAZip }
        guard u16(end + 4) == 0, u16(end + 6) == 0, u16(end + 8) == u16(end + 10),
              end + 22 + u16(end + 20) == bytes.count, u32(end + 16) + u32(end + 12) == end else { throw ZipError.notAZip }
        let count = u16(end + 10)
        var cursor = u32(end + 16)
        guard count <= maxFiles * 5 else { throw ZipError.tooManyFiles }

        var entries: [Source] = []
        var failed: [Failure] = []
        var names = Set<String>()
        var total = 0
        for _ in 0..<count {
            guard cursor + 46 <= bytes.count, u32(cursor) == 0x0201_4B50 else { throw ZipError.notAZip }
            let flags = u16(cursor + 8)
            let method = u16(cursor + 10)
            let compressed = u32(cursor + 20)
            let size = u32(cursor + 24)
            let nameLength = u16(cursor + 28)
            let extra = u16(cursor + 30)
            let comment = u16(cursor + 32)
            let offset = u32(cursor + 42)
            guard cursor + 46 + nameLength + extra + comment <= end else { throw ZipError.notAZip }
            let name = String(decoding: bytes[(cursor + 46)..<(cursor + 46 + nameLength)], as: UTF8.self)
            cursor += 46 + nameLength + extra + comment

            func reject(_ reason: String) { failed.append(Failure(name: name, error: .invalid(reason))) }
            guard isSafe(name) else {
                reject("unsafe path in the zip")
                continue
            }
            let leaf = name.split(separator: "/").last.map(String.init) ?? name
            guard !name.hasSuffix("/"), !name.hasPrefix("__MACOSX/"), !leaf.hasPrefix("."), leaf.lowercased().hasSuffix(".json") else { continue }
            guard entries.count + failed.count < maxFiles else { throw ZipError.tooManyFiles }
            guard names.insert(name.lowercased()).inserted else {
                reject("another file in the zip has the same name")
                continue
            }
            guard flags & 1 == 0 else {
                reject("the file is encrypted")
                continue
            }
            total += size
            guard total <= maxTotalBytes, size <= maxTotalBytes else { throw ZipError.tooLarge }
            guard offset + 30 <= bytes.count, u32(offset) == 0x0403_4B50 else {
                reject("the file is damaged")
                continue
            }
            let start = offset + 30 + u16(offset + 26) + u16(offset + 28)
            guard start + compressed <= u32(end + 16), u16(offset + 8) == method, u16(offset + 6) == flags,
                  u16(offset + 26) == nameLength, !name.utf8.contains(0),
                  bytes[(offset + 30)..<(offset + 30 + nameLength)].elementsEqual(name.utf8),
                  method != 0 || size == compressed else {
                reject("the file is damaged")
                continue
            }
            let stored = Array(bytes[start..<(start + compressed)])
            switch method {
            case 0: entries.append(Source(name: name, text: decoded(Data(stored))))
            case 8:
                if let content = inflate(stored, size: size) {
                    entries.append(Source(name: name, text: decoded(Data(content))))
                } else {
                    reject("the file is damaged")
                }
            default: reject("unsupported compression")
            }
        }
        return (entries, failed)
    }

    /// Raw DEFLATE, into exactly the size the archive declares (so a bomb can't grow past it).
    static func inflate(_ input: [UInt8], size: Int) -> [UInt8]? {
        guard size > 0 else { return [] }
        var output = [UInt8](repeating: 0, count: size + 1)
        let written = input.withUnsafeBufferPointer { source -> Int in
            output.withUnsafeMutableBufferPointer { destination -> Int in
                guard let from = source.baseAddress, let into = destination.baseAddress else { return 0 }
                return compression_decode_buffer(into, size + 1, from, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { return nil }
        output.removeLast()
        return output
    }

    // MARK: The pipeline

    /// What makes two designs the same: everything but ids and dates. The other screen's layouts count too.
    public static func fingerprint(spec: WidgetSpec, colors: [String: String], parked: [String: WidgetSpec]? = nil) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        func body(_ spec: WidgetSpec) -> String {
            var plain = spec
            plain.id = ""
            return (try? encoder.encode(plain)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
        let others = (parked ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key):\(body($0.value))" }.joined()
        return body(spec) + others + colors.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
    }

    /// Runs every source through the import pipeline. Duplicates of `existing` (or of an earlier
    /// source) are skipped; a new design with a taken name gets " (2)". Cancelling the task keeps what is done
    /// and counts the rest in `skipped`.
    public static func run(_ sources: [Source], existing: [SavedDesign], language: String, size: SizeChoice = .auto,
                           progress: (Int) -> Void = { _ in }) -> Summary {
        var summary = Summary()
        guard sources.count <= maxFiles, sources.reduce(0, { $0 + $1.text.utf8.count }) <= maxTotalBytes else {
            summary.failed.append(Failure(name: "Import", error: .tooLarge))
            return summary
        }
        var seen = Set(existing.map { fingerprint(spec: $0.spec, colors: $0.colors, parked: $0.parked) })
        var names = Set(existing.map(\.name))
        for (index, source) in sources.enumerated() {
            if Task.isCancelled {
                summary.skipped = sources[index...].map(\.name)
                break
            }
            progress(index)
            do {
                let widget = try ExternalAI.importWidget(source.text, size: size)
                guard seen.insert(fingerprint(spec: widget.spec, colors: widget.colors, parked: widget.parked)).inserted else {
                    summary.duplicates.append(source.name)
                    continue
                }
                var design = widget.design(language: language)
                design.name = uniqueName(design.name, taken: names)
                names.insert(design.name)
                var fixed = !widget.autoWired.isEmpty
                if case .fixed = widget.layout { fixed = true }
                summary.added.append(Added(design: design, fixed: fixed, needsEditing: widget.needsEditing))
            } catch let error as ExternalAI.ImportError {
                summary.failed.append(Failure(name: source.name, error: error))
            } catch {
                summary.failed.append(Failure(name: source.name, error: .noJSON))
            }
        }
        progress(sources.count - summary.skipped.count)
        return summary
    }

    public static func uniqueName(_ name: String, taken: Set<String>) -> String {
        guard taken.contains(name) else { return name }
        var number = 2
        while taken.contains("\(name) (\(number))") { number += 1 }
        return "\(name) (\(number))"
    }

    /// One message for the AI that wrote the files, naming each failure.
    public static func fixRequest(_ failures: [Failure]) -> String {
        let lines = failures.map { "\($0.name): \(ExternalAI.fixRequest(for: $0.error))" }
        return "Widget Studio could not import these widgets. Fix and test each one, then send all the corrected files again in one .zip, one .json file per widget.\n\n"
            + lines.joined(separator: "\n\n")
    }
}
