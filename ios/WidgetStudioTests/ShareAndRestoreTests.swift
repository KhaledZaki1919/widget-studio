import Foundation
import Testing
import WidgetKitCore
@testable import WidgetStudio

/// Sharing saved designs as one file and getting them back (ADR-036, ADR-047).
@MainActor
struct ShareAndRestoreTests {
    private func model() throws -> DesignsModel {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return DesignsModel(store: SharedStore(location: StoreLocation(directory: folder, appGroupID: "group.test", source: .compiled)))
    }

    private func design(_ name: String) throws -> SavedDesign {
        SavedDesign(name: name, template: try #require(TemplateLibrary.template(id: "mono.countdown.trip")))
    }

    @Test func severalDesignsTravelInOneFileOnce() throws {
        let sender = try model()
        for name in ["One", "Two"] { try sender.add(design(name), imageData: nil) }
        let file = try sender.shareFile(sender.designs, name: "pack-\(UUID().uuidString)")
        #expect(file.pathExtension == "wsbackup")

        let receiver = try model()
        let loaded = BulkImport.load(urls: [file])
        #expect(loaded.failed.isEmpty && loaded.shared.count == 2)
        #expect(receiver.restore(loaded.shared).added.count == 2)
        #expect(Set(receiver.designs.map(\.name)) == ["One", "Two"])
        #expect(Set(receiver.designs.map(\.id)).isDisjoint(with: sender.designs.map(\.id)))
        // The same file again adds nothing, and an edited design comes back beside the edit.
        let again = receiver.restore(BulkImport.load(urls: [file]).shared)
        #expect(again.added.isEmpty && again.duplicates == 2)
        receiver.rename(try #require(receiver.designs.first { $0.name == "One" }), to: "Mine")
        #expect(receiver.restore(BulkImport.load(urls: [file]).shared).added.map(\.name) == ["One"])
        #expect(Set(receiver.designs.map(\.name)) == ["One", "Two", "Mine"])
    }

    @Test func oneDesignIsADesignFile() throws {
        let sender = try model()
        let file = try sender.shareFile([sender.add(design("Solo"), imageData: nil)], name: "solo-\(UUID().uuidString)")
        #expect(file.pathExtension == "widgetstudio")
        #expect(BulkImport.load(urls: [file]).shared.map(\.design.name) == ["Solo"])
    }

    /// Tapping a shared file in a chat opens this app only if both types are declared.
    @Test func sharedFileTypesAreDeclared() throws {
        let exported = try #require(Bundle.main.object(forInfoDictionaryKey: "UTExportedTypeDeclarations") as? [[String: Any]])
        let extensions = exported.compactMap { ($0["UTTypeTagSpecification"] as? [String: Any])?["public.filename-extension"] as? [String] }.flatMap { $0 }
        #expect(Set(extensions) == [DesignSharing.designExtension, DesignSharing.backupExtension])
        let documents = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        let handled = documents.compactMap { $0["LSItemContentTypes"] as? [String] }.flatMap { $0 }
        #expect(exported.compactMap { $0["UTTypeIdentifier"] as? String }.allSatisfy(handled.contains))
    }
}
