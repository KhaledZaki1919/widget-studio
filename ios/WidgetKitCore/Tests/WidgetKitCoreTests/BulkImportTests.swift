import Foundation
import Testing
@testable import WidgetKitCore

/// Bulk import (ADR-027). The zips are in `Fixtures/Bulk`; the Kotlin tests read the same files.
struct BulkImportTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Bulk")
    static let widget = """
    {"inventory":["time"],"name":{"en":"One","ar":"One"},"family":"small","theme":"dark",\
    "palette":{"bg":"#101418","fg":"#F5F5F5","accent":"#FF5A36"},\
    "background":{"type":"solid","color":"@bg"},"fields":[],\
    "layers":[{"type":"stack","axis":"vertical","frame":{"x":12,"y":40,"w":146,"h":90},"children":[\
    {"type":"text","value":{"en":"{{time.hh}}","ar":"{{time.hh}}"},"font":{"family":"dot","size":44},"color":"@fg"}]}]}
    """

    @Test func independentDestinationsAndPartialFailure() throws {
        let bytes = try Data(contentsOf: Self.folder.appendingPathComponent("destinations.zip"))
        let files = try BulkImport.contents(data: bytes, name: "widgets.zip").sources
        let result = BulkImport.run(files, existing: [], language: "en")
        #expect(result.added.map(\.design.spec.family) == [.small, .inline])
        #expect(Set(result.added.map(\.design.id)).count == 2)
        #expect(result.failed.map(\.name) == ["broken.json"])
        var damaged = bytes
        damaged[30] = 46
        // One damaged file is reported; the others still come in (ADR-047).
        let partial = try BulkImport.readZip(damaged)
        #expect(partial.failed.count == 1 && partial.entries.count == files.count - 1)
        #expect(throws: BulkImport.ZipError.self) { try BulkImport.readZip(Data(count: BulkImport.maxTotalBytes + 1)) }
    }

    @Test func splitsArraysAndObjectsInARow() {
        #expect(BulkImport.split(Self.widget).count == 1)
        #expect(BulkImport.split("[\(Self.widget),\(Self.widget)]").count == 2)
        #expect(BulkImport.split("```json\n\(Self.widget)\n```\nand\n```json\n\(Self.widget)\n```").count == 2)
        #expect(BulkImport.split("{\"widgets\":[\(Self.widget),\(Self.widget),\(Self.widget)]}").count == 3)
        // A brace inside a string doesn't end the object.
        #expect(BulkImport.split("{\"a\":\"}{\"}").count == 1)
        #expect(BulkImport.split("no json here") == ["no json here"])
    }

    @Test func readsNestedZipsAndIgnoresOtherFiles() throws {
        let data = try Data(contentsOf: Self.folder.appendingPathComponent("nested.zip"))
        let entries = try BulkImport.readZip(data).entries
        #expect(entries.map(\.name).sorted() == ["a.json", "deep/er/c.json", "deep/stored.json"])
        #expect(entries.allSatisfy { $0.text.contains("layers") })
    }

    @Test func rejectsPathTraversal() throws {
        #expect(!BulkImport.isSafe("../x.json") && !BulkImport.isSafe("/etc/x.json") && !BulkImport.isSafe("a/../../x.json"))
        #expect(!BulkImport.isSafe("a\\x.json") && !BulkImport.isSafe("C:/x.json") && BulkImport.isSafe("a/b.json"))
        let data = try Data(contentsOf: Self.folder.appendingPathComponent("traversal.zip"))
        let zip = try BulkImport.readZip(data)
        #expect(zip.failed.contains { $0.error == .invalid("unsafe path in the zip") })
        #expect(zip.entries.allSatisfy { BulkImport.isSafe($0.name) })
    }

    @Test func aFileThatIsNoZipSaysSo() {
        #expect(throws: BulkImport.ZipError.self) { try BulkImport.readZip(Data("PK\u{03}\u{04}broken".utf8)) }
    }

    @Test func runAddsSkipsDuplicatesAndNumbersNames() throws {
        let other = Self.widget.replacingOccurrences(of: "{{time.hh}}", with: "{{time.mm}}")
        let sources = [BulkImport.Source(name: "1", text: Self.widget), BulkImport.Source(name: "2", text: Self.widget),
                       BulkImport.Source(name: "3", text: other), BulkImport.Source(name: "4", text: "nope"),
                       BulkImport.Source(name: "5", text: "{\"layers\":[]}")]
        let summary = BulkImport.run(sources, existing: [], language: "en")
        #expect(summary.added.map(\.design.name) == ["One", "One (2)"])
        #expect(summary.duplicates == ["2"])
        #expect(summary.failed.map(\.name) == ["4", "5"])
        #expect(BulkImport.fixRequest(summary.failed).contains("4:"))
        // What is already saved counts too.
        let again = BulkImport.run([sources[0]], existing: summary.added.map(\.design), language: "en")
        #expect(again.added.isEmpty && again.duplicates == ["1"])
    }

    /// A stored (uncompressed) zip, so a test can repeat a name.
    static func zip(_ files: [(name: String, text: String)]) -> Data {
        var local = Data()
        var central = Data()
        func u16(_ value: Int) -> Data { Data([UInt8(value & 255), UInt8(value >> 8 & 255)]) }
        func u32(_ value: Int) -> Data { u16(value & 0xFFFF) + u16(value >> 16) }
        func join(_ parts: [Data]) -> Data { parts.reduce(Data(), +) }
        for file in files {
            let name = Data(file.name.utf8)
            let body = Data(file.text.utf8)
            let offset = local.count
            let sizes = join([u32(body.count), u32(body.count), u16(name.count), u16(0)])
            let shared = join([u16(0), u16(0), u32(0), u32(0), sizes])
            local += join([u32(0x0403_4B50), u16(20), shared, name, body])
            central += join([u32(0x0201_4B50), u16(20), u16(20), shared, u16(0), u16(0), u16(0), u32(0), u32(offset), name])
        }
        let counts = join([u32(0), u16(files.count), u16(files.count)])
        return join([local, central, u32(0x0605_4B50), counts, u32(central.count), u32(local.count), u16(0)])
    }

    @Test func repeatedNamesInAZipAreReported() throws {
        let zip = try BulkImport.readZip(Self.zip([("a.json", Self.widget), ("A.json", Self.widget), ("b.json", Self.widget)]))
        #expect(zip.entries.map(\.name) == ["a.json", "b.json"])
        #expect(zip.failed.map(\.name) == ["A.json"])
    }

    /// Nothing over the limit disappears without a word.
    @Test func filesOverTheLimitAreReported() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for index in 0..<(BulkImport.maxFiles + 3) {
            try "{}".write(to: folder.appendingPathComponent("\(index).json"), atomically: false, encoding: .utf8)
        }
        let loaded = BulkImport.load(urls: [folder])
        #expect(loaded.sources.count == BulkImport.maxFiles && loaded.failed.map(\.name) == ["+3"])
    }

    @Test func designsThatDifferOnlyOnTheLockScreenAreNotDuplicates() throws {
        let other = ExternalAITests.allSizes.replacingOccurrences(of: "\"size\":28,\"weight\":\"bold\"", with: "\"size\":24,\"weight\":\"bold\"")
        #expect(other != ExternalAITests.allSizes)
        let sources = [ExternalAITests.allSizes, other, other].enumerated().map { BulkImport.Source(name: "\($0.offset)", text: $0.element) }
        let summary = BulkImport.run(sources, existing: [], language: "en")
        #expect(summary.added.count == 2 && summary.duplicates == ["2"])
    }

    @Test func stoppingKeepsWhatIsDoneAndNamesTheRest() async {
        let sources = (0..<3).map { BulkImport.Source(name: "\($0)", text: Self.widget) }
        let task = Task { () -> BulkImport.Summary in
            withUnsafeCurrentTask { $0?.cancel() }
            return BulkImport.run(sources, existing: [], language: "en")
        }
        let summary = await task.value
        #expect(summary.added.isEmpty && summary.failed.isEmpty && summary.skipped == ["0", "1", "2"])
    }

    /// A shared design or a backup is recognized, even when a chat app renamed it (ADR-047).
    @Test func sharedFilesAndBackupsComeIn() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let design = try ExternalAI.importWidget(ExternalAITests.allSizes).design(language: "en")
        try DesignSharing.encode(design, image: Data([1])).write(to: folder.appendingPathComponent("one.widgetstudio"))
        try DesignSharing.backup([design, design]) { _ in nil }.write(to: folder.appendingPathComponent("two.json"))
        try Data("nope".utf8).write(to: folder.appendingPathComponent("bad.wsbackup"))
        let loaded = BulkImport.load(urls: [folder])
        #expect(loaded.shared.count == 3 && loaded.sources.isEmpty && loaded.failed.map(\.name) == ["bad.wsbackup"])
        // The same design keeps its identity through a file; another photo or name changes it.
        let copy = try #require(loaded.shared.first { $0.image != nil })
        #expect(DesignSharing.identity(copy.design, image: copy.image) == DesignSharing.identity(design, image: Data([1])))
        #expect(DesignSharing.identity(design, image: nil) != DesignSharing.identity(design, image: Data([1])))
    }

    @Test func eachDesignGoesThroughAutoWire() {
        let battery = Self.widget.replacingOccurrences(of: "{{time.hh}}", with: "22 %").replacingOccurrences(of: "\"One\"", with: "\"Battery\"")
        let summary = BulkImport.run([BulkImport.Source(name: "b", text: battery)], existing: [], language: "en")
        #expect(summary.fixedCount == 1)
        #expect(summary.added.first.map { WiringScore.ids(in: $0.design.spec).contains("battery.level") } == true)
    }

    @Test func loadsFilesAndFolders() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Self.widget.write(to: folder.appendingPathComponent("a.json"), atomically: true, encoding: .utf8)
        try Self.widget.write(to: folder.appendingPathComponent("sub/b.json"), atomically: true, encoding: .utf8)
        try "skip".write(to: folder.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        try Data(contentsOf: Self.folder.appendingPathComponent("nested.zip")).write(to: folder.appendingPathComponent("sub/more.zip"))
        let loaded = BulkImport.load(urls: [folder])
        #expect(loaded.sources.count == 5)
        #expect(loaded.failed.isEmpty)
        let missing = BulkImport.load(urls: [folder.appendingPathComponent("gone.json")])
        #expect(missing.failed.first?.error == .unreadable)
    }
}

extension BulkImportTests {
    @Test func mixedTrackersRetainActionsAndReportInvalidSiblings() throws {
        let folder = Self.folder.deletingLastPathComponent().appendingPathComponent("WidgetState")
        let data = try Data(contentsOf: folder.appendingPathComponent("mixed-trackers.zip"))
        let batch = try BulkImport.contents(data: data, name: "trackers.zip")
        let result = BulkImport.run(batch.sources, existing: [], language: "ar")
        #expect(result.failed.map(\.name).sorted() == ["broken.json", "frozen.json"])
        let designs = result.added.map(\.design)
        #expect(Set(designs.map(\.id)).count == 6)
        for design in designs {
            #expect(design.spec.state?.isEmpty == false)
            #expect(design.spec.allLayers.contains { layer in
                if case .button(let b) = layer.content { return b.action.rawValue == "state.run" }
                return false
            })
        }
        let variables = designs.flatMap { $0.spec.state ?? [] }
        #expect(variables.contains { $0.key == "coffee" && $0.goal == 3 && $0.reset == .daily })
        #expect(variables.contains { $0.key == "sessions" && $0.goal == 5 && $0.reset == .weekly })
        let repeatImport = BulkImport.run(batch.sources, existing: designs, language: "ar")
        #expect(repeatImport.added.isEmpty)
        #expect(repeatImport.duplicates.count == 6)
    }
}
