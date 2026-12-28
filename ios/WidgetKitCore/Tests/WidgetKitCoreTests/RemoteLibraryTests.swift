import Foundation
import Testing
@testable import WidgetKitCore

/// Templates published from the dashboard (ADR-053), against a server made of a dictionary.
struct RemoteLibraryTests {
    private struct Offline: Error {}

    private final class Server: @unchecked Sendable {
        var documents: [String: Data] = [:]
        var requests: [String] = []

        func publish(_ revision: Int, _ templates: [(id: String, file: Data, status: RemoteLibrary.Status)]) throws -> RemoteConfiguration.Library {
            let items = templates.map { RemoteLibrary.Item(id: $0.id, sha256: RemoteLibrary.digest($0.file), status: $0.status, topics: ["clock"]) }
            for item in templates { documents["templateBlobs/" + RemoteLibrary.digest(item.file)] = item.file }
            let index = try JSONEncoder().encode(RemoteLibrary.Index(revision: revision, templates: items))
            documents["libraryIndexes/production-\(revision)"] = index
            var library = RemoteConfiguration.Library()
            library.revision = revision
            library.sha256 = RemoteLibrary.digest(index)
            return library
        }

        func get(_ path: String) throws -> Data {
            requests.append(path)
            guard let data = documents[path] else { throw Offline() }
            return data
        }
    }

    private func location() -> StoreLocation {
        StoreLocation(directory: FileManager.default.temporaryDirectory.appendingPathComponent("Library-\(UUID().uuidString)"), appGroupID: nil, source: nil)
    }

    private func file(_ template: String = "mono.clock.digital", name: String = "Published") throws -> Data {
        var spec = try #require(TemplateLibrary.template(id: template))
        spec.name = .localized(en: name, ar: name)
        // Sorted, so the same template has the same digest every time.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(spec)
    }

    @discardableResult
    private func sync(_ server: Server, _ library: RemoteConfiguration.Library, _ place: StoreLocation, version: String = "1.0") async throws -> RemoteLibrary.Report {
        try await RemoteLibrary.sync(to: library, environment: .production, appVersion: version, location: place) { try server.get($0) }
    }

    private func controls(_ place: StoreLocation) -> RemoteControls {
        RemoteConfigStore(cache: DataCache(location: place), environment: .production, appVersion: "1.0").controls()
    }

    @Test func installsUpdatesAndHides() async throws {
        let (server, place) = (Server(), location())
        let first = try server.publish(1, [("remote.a", file(name: "A"), .published), ("remote.lock", file("mono.lock.clock"), .published)])
        let report = try await sync(server, first, place)
        #expect(report.added == ["remote.a", "remote.lock"] && report.changed && report.refused.isEmpty)
        let templates = RemoteLibrary.templates(location: place)
        #expect(templates.map(\.id) == ["remote.a", "remote.lock"] && templates[1].family.isLockScreen)
        #expect(controls(place).offers(templates[0]) && controls(place).topics("remote.a") == [.clock])
        // Nothing new: not one request.
        server.requests = []
        #expect(try await !sync(server, first, place).changed)
        #expect(server.requests.isEmpty)

        let second = try server.publish(2, [("remote.a", file(name: "A2"), .published), ("remote.lock", file("mono.lock.clock"), .disabled)])
        try await sync(server, second, place)
        #expect(server.requests.count == 2)
        #expect(RemoteLibrary.templates(location: place).map { $0.name.resolved(language: "en") } == ["A2"])
        #expect(controls(place).isDisabled("remote.lock") && !controls(place).isDisabled("remote.a"))
        // Out of the list, but a widget that already shows it goes on.
        try await sync(server, server.publish(3, []), place)
        #expect(RemoteLibrary.templates(location: place).isEmpty)
        #expect((try? RemoteLibrary.load(id: "remote.a", location: place).get()) != nil)
        #expect(!controls(place).isDisabled("remote.a"))
    }

    @Test func badFilesNeverReachTheGallery() async throws {
        let (server, place) = (Server(), location())
        let good = try file(name: "Good")
        try await sync(server, server.publish(1, [("remote.a", good, .published)]), place)
        let broken = Data(#"{"schemaVersion":1,"id":"x"}"#.utf8)
        let unknown = Data(String(decoding: good, as: UTF8.self).replacingOccurrences(of: "{{time.hh}}", with: "{{secret.key}}").utf8)
        let library = try server.publish(2, [("remote.a", broken, .published), ("remote.b", Data("not json".utf8), .published), ("remote.c", unknown, .published),
                                             ("remote.d", file(name: "D"), .published)])
        let report = try await sync(server, library, place)
        #expect(Set(report.refused.keys) == ["remote.a", "remote.b", "remote.c"])
        // The version of `a` that works stays.
        #expect(RemoteLibrary.templates(location: place).map { $0.name.resolved(language: "en") } == ["Good", "D"])
    }

    @Test func aFailedDownloadChangesNothing() async throws {
        let (server, place) = (Server(), location())
        try await sync(server, server.publish(1, [("remote.a", file(name: "A"), .published)]), place)
        var library = try server.publish(2, [("remote.b", file(name: "B"), .published)])
        let blob = "templateBlobs/" + RemoteLibrary.digest(try file(name: "B"))
        let content = server.documents.removeValue(forKey: blob)
        await #expect(throws: Offline.self) { try await sync(server, library, place) }
        #expect(RemoteLibrary.templates(location: place).map(\.id) == ["remote.a"])
        // Changed on the way.
        server.documents[blob] = Data("{}".utf8)
        await #expect(throws: RemoteLibrary.SyncError.badTemplate) { try await sync(server, library, place) }
        server.documents[blob] = content
        library.sha256 = String(repeating: "0", count: 64)
        await #expect(throws: RemoteLibrary.SyncError.badIndex) { try await sync(server, library, place) }
        #expect(RemoteLibrary.templates(location: place).map(\.id) == ["remote.a"])
    }

    @Test func idsCannotReplaceBundledTemplatesOrLeaveTheFolder() async throws {
        let (server, place) = (Server(), location())
        for id in ["mono.clock.digital", "remote.../x", "remote." + String(repeating: "a", count: 80)] {
            let library = try server.publish(1, [(id, file(), .published)])
            await #expect(throws: RemoteLibrary.SyncError.badIndex, "\(id)") { try await sync(server, library, place) }
        }
        #expect(RemoteLibrary.file("../remote.a", place) == nil && RemoteLibrary.file("mono.clock.digital", place) == nil)
    }

    @Test func aNewAppVersionLooksAgain() async throws {
        let (server, place) = (Server(), location())
        let library = try server.publish(1, [("remote.a", Data("{}".utf8), .published)])
        try await sync(server, library, place)
        server.requests = []
        try await sync(server, library, place)
        #expect(server.requests.isEmpty)
        try await sync(server, library, place, version: "1.1")
        #expect(server.requests.count == 2)
    }

    @Test func filesForAnotherAIWorkToo() throws {
        #expect(try RemoteLibrary.convert(Data(ExternalAI.example.utf8), id: "remote.example").id == "remote.example")
    }

    /// The design a user saved from a template has nothing to do with the list any more.
    @Test func savedDesignsSurvive() async throws {
        let (server, place) = (Server(), location())
        try await sync(server, server.publish(1, [("remote.a", file(), .published)]), place)
        let store = SharedStore(location: place)
        let spec = try #require(RemoteLibrary.templates(location: place).first)
        let design = SavedDesign(name: "Mine", template: spec)
        try store.save(design)
        try await sync(server, server.publish(2, [("remote.a", file(), .disabled)]), place)
        if case .design(let found) = WidgetPicker.resolve(itemID: "design:\(design.id)", store: store) { #expect(found.name == "Mine") } else { Issue.record("saved design lost") }
        #expect(store.designs().count == 1)
    }
}
