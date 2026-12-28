import CryptoKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UIKit
import WidgetKitCore
@testable import WidgetStudio

/// Sharing saved designs, getting them back, and what Free allows (ADR-036, ADR-047, ADR-048).
@MainActor
struct ShareAndRestoreTests {
    static let pro = Membership.resolve([ProRight(plan: .lifetime, transactionID: 1, purchased: .distantPast)], now: .now)

    private func model(_ membership: Membership = .free) throws -> DesignsModel {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = DesignsModel(store: SharedStore(location: StoreLocation(directory: folder, appGroupID: "group.test", source: .compiled)))
        model.membership = { membership }
        return model
    }

    private func design(_ name: String, template: String = "mono.countdown.trip") throws -> SavedDesign {
        SavedDesign(name: name, template: try #require(TemplateLibrary.template(id: template)))
    }

    private func review(_ urls: [URL], _ model: DesignsModel) -> ImportReview {
        ImportReview.make(BulkRequest(urls: urls), retrying: nil, saved: model.designs, store: model.store, language: "en") { _, _ in }
    }

    private func denied(_ change: () throws -> Void) -> AccessDecision? {
        do { try change() } catch { return (error as? AccessDenied)?.decision }
        return nil
    }

    // MARK: Free and Pro

    @Test func freeKeepsFiveAndEditsThemAll() throws {
        let model = try model()
        for index in 1...5 { try model.save(design("\(index)"), newPhoto: nil) }
        #expect(denied { try model.save(design("6"), newPhoto: nil) } == .upgrade(.designLimit))
        #expect(denied { try model.duplicate(model.designs[0], name: "Copy") } == .upgrade(.designLimit))
        #expect(model.designs.count == 5)
        var edited = model.designs[0]
        edited.name = "Edited"
        try model.save(edited, newPhoto: nil)
        #expect(model.designs.contains { $0.name == "Edited" })
        model.membership = { Self.pro }
        try model.save(design("6"), newPhoto: nil)
        try model.save(design("7"), newPhoto: nil)
        // Expired: everything stays and can be edited, only new ones wait.
        let before = model.designs
        model.membership = { .free }
        model.reload()
        #expect(model.designs == before)
        try model.save(model.designs[6], newPhoto: nil)
        #expect(denied { try model.save(design("8"), newPhoto: nil) } == .upgrade(.designLimit))
        #expect(model.designs.count == 7)
    }

    @Test func beforeStoreKitAnswersNothingIsRefusedForGood() throws {
        let model = try model(.unknown)
        #expect(denied { try model.save(design("1", template: "mono.countdown.trip"), newPhoto: nil) } != .upgrade(.designLimit))
    }

    @Test func proTemplatesAndStylesNeedPro() throws {
        let model = try model()
        let premium = try design("Signal", template: "pro.signal.clock")
        #expect(denied { try model.save(premium, newPhoto: nil) } == .upgrade(.premiumDesign))
        // A sender can't talk the check away by renaming the template.
        var renamed = premium
        renamed.templateID = "mono.countdown.trip"
        #expect(denied { try model.save(renamed, newPhoto: nil) } == .upgrade(.premiumDesign))
        #expect(denied { try model.save(design("Styled"), newPhoto: nil, proTools: [.gradient]) } == .upgrade(.advancedStyle))
        #expect(model.designs.isEmpty)
        model.membership = { Self.pro }
        try model.save(premium, newPhoto: nil)
        model.membership = { .free }
        var edited = model.designs[0]
        edited.name = "Mine"
        try model.save(edited, newPhoto: nil)
        #expect(model.designs.map(\.name) == ["Mine"])
    }

    @Test func proStylesFollowUndo() throws {
        let editor = EditorModel(design: try design("Undo"), isNew: true, photo: nil)
        #expect(editor.pendingTools.isEmpty)
        editor.apply(.gradient) { ProStyle.apply(ProStyle.gradients[0], to: $0) }
        #expect(editor.pendingTools == [.gradient])
        editor.design.name = "Kept"
        editor.commitStep()
        editor.removeProStyles()
        #expect(editor.pendingTools.isEmpty && editor.design.name == "Kept")
        editor.undo()
        #expect(editor.pendingTools == [.gradient])
    }

    // MARK: Files

    @Test func severalDesignsTravelInOneFileWithPro() throws {
        let sender = try model(Self.pro)
        for (name, template) in [("One", "mono.countdown.trip"), ("Two", "mono.weather.forecast")] { try sender.save(design(name, template: template), newPhoto: nil) }
        let file = try sender.bundleFile(sender.designs, includePhotos: false)
        #expect(file.pathExtension == "wsbackup")
        let receiver = try model()
        let found = review([file], receiver)
        #expect(found.candidates.count == 2 && !found.isRecovery)
        // Free sees them and is asked before anything is saved.
        #expect(denied { try receiver.add(found.candidates) } == .upgrade(.bulkImport))
        #expect(receiver.designs.isEmpty)
        receiver.membership = { Self.pro }
        #expect(try receiver.add(found.candidates).count == 2)
        #expect(Set(receiver.designs.map(\.name)) == ["One", "Two"])
        #expect(Set(receiver.designs.map(\.id)).isDisjoint(with: sender.designs.map(\.id)))
        let again = review([file], receiver)
        #expect(again.candidates.isEmpty && again.duplicates == 2)
        sender.membership = { .free }
        #expect(denied { _ = try sender.bundleFile(sender.designs, includePhotos: false) } == .upgrade(.batchShare))
    }

    /// One's own backup comes back whatever the membership; the same file elsewhere is an ordinary import.
    @Test func ownBackupIsAlwaysRestored() throws {
        let owner = try model(Self.pro)
        for index in 1...7 { try owner.save(design("\(index)"), newPhoto: nil) }
        let file = try owner.backupFile(name: "backup")
        owner.membership = { .free }
        owner.delete(owner.designs[0])
        let found = review([file], owner)
        #expect(found.isRecovery && found.candidates.count == 1)
        #expect(try owner.add(found.candidates, isRecovery: found.isRecovery).count == 1)
        #expect(owner.designs.count == 7)
    }

    @Test func fourPlusTwoImportsNeverExceedFive() async throws {
        let model = try model()
        for index in 1...4 { try model.save(design("\(index)"), newPhoto: nil) }
        let candidates = try ["A", "B"].map { ImportCandidate(design: try design($0), image: nil) }
        await withTaskGroup(of: Void.self) { group in
            for candidate in candidates { group.addTask { @MainActor in _ = try? model.add([candidate]) } }
        }
        #expect(model.designs.count == 5)
    }

    // MARK: The shared picture

    /// The final PNG, not just the code, gives the design back, also after a chat app shrank it.
    @Test func theSharedPictureIsTheDesign() async throws {
        let export = ProcessInfo.processInfo.environment["WS_EXPORT_DIR"].map(URL.init(fileURLWithPath:))
        for (id, language) in [("mono.weather.forecast", "en"), ("mono.prayer.day", "ar"), ("pro.signal.clock", "en"), ("pro.lock.day", "ar"), ("mono.countdown.trip", "en")] {
            let template = try #require(TemplateLibrary.template(id: id))
            let original = SavedDesign(name: template.name.resolved(language: language), template: template)
            let package = try await SharePackage.make(original, photo: nil, options: .init(), language: language)
            let card = try #require(package.card, "\(id): no picture")
            let image = try #require(QRCodeImage.upright(try Data(contentsOf: card)))
            #expect(image.width == ShareCard.width)
            let text = try #require(QRCodeImage.read(image).first, "\(id)")
            guard case .design(let scanned) = try WidgetQR.read(text) else {
                Issue.record("\(id) needs a file")
                continue
            }
            let file = try #require(BulkImport.load(urls: [package.file]).shared.first?.design)
            #expect(DesignSharing.fingerprint(scanned) == DesignSharing.fingerprint(package.design), "\(id)")
            #expect(DesignSharing.fingerprint(file) == DesignSharing.fingerprint(scanned), "\(id): file and code differ")
            // Rotated a quarter turn by the camera's EXIF, as phones store photos.
            let turned = try #require(UIImage(cgImage: image, scale: 1, orientation: .right).jpegData(compressionQuality: 0.6))
            #expect(QRCodeImage.upright(turned).map(QRCodeImage.read) == [text], "\(id): rotated")
            if let export {
                try FileManager.default.createDirectory(at: export, withIntermediateDirectories: true)
                for url in [package.file, card] {
                    let target = export.appendingPathComponent("\(id).\(language)." + url.pathExtension)
                    try? FileManager.default.removeItem(at: target)
                    try FileManager.default.copyItem(at: url, to: target)
                }
            }
            package.remove()
            #expect(!FileManager.default.fileExists(atPath: package.folder.path))
        }
    }

    /// How many codes each reading step gets from both card layouts, so one failed run says where a code was lost (ADR-056).
    /// The cards themselves go to the snapshots artifact.
    private func readingReport(_ design: SavedDesign) throws -> String {
        let clean = ShareSanitizer.sanitize(design, hasPhoto: false).design
        let payload = try WidgetQR.payload(for: clean, file: DesignSharing.encode(clean, image: nil))
        var lines = ["\(payload.mode.rawValue), \(payload.codes.count) codes, \(payload.text.utf8.count) characters"]
        guard let widget = ShareCard.widget(clean, photo: nil, language: "en") else { return "no preview" }
        for prefersLargeCodes in [false, true] {
            let layout = prefersLargeCodes ? "large" : "roomy"
            guard let png = ShareCard.compose(widget: widget, name: clean.name, payload: payload, language: "en", prefersLargeCodes: prefersLargeCodes),
                  let full = QRCodeImage.upright(png), let small = QRCodeImage.upright(png, maxSide: 1_600),
                  let jpeg = UIImage(cgImage: small).jpegData(compressionQuality: 0.7), let chat = QRCodeImage.upright(jpeg) else {
                lines.append("\(layout): no card")
                continue
            }
            for (name, image) in [("png", full), ("chat", chat)] {
                let once = Set(QRCodeImage.read(image)).intersection(payload.codes).count
                let all = Set(QRCodeImage.readAll(image)).intersection(payload.codes).count
                lines.append("\(layout) \(name) \(image.width)x\(image.height): first look \(once), closer look \(all)")
            }
            if let export = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
                try? png.write(to: URL(fileURLWithPath: export).appendingPathComponent("share-card-\(layout)-failed.png"))
            }
        }
        return lines.joined(separator: "; ")
    }

    /// ADR-050: too large for one code, and the picture alone is still enough, as sent and after a chat compressed it.
    @Test func aLargeDesignTravelsInThePictureAlone() async throws {
        var large = try design("Large", template: "mono.weather.forecast")
        for index in 0..<20 {
            // The same texts every time, but hard to compress. With random ones Vision now and then missed one of the drawn
            // codes, and the share rightly fell back to the file.
            let label = (0..<6).map { word in
                SHA256.hash(data: Data("\(index)-\(word)".utf8)).prefix(4).map { String(format: "%02X", $0) }.joined()
            }.joined(separator: " ")
            large.spec.layers.append(Layer(frame: Frame(x: 10, y: Double(index), w: 100, h: 14),
                                           content: .text(TextLayer(value: .plain(label), font: FontSpec(family: "system", size: 10), color: "@fg"))))
        }
        let package = try await SharePackage.make(large, photo: nil, options: .init(), language: "en")
        #expect(package.mode == .parts)
        if package.mode != .parts {
            let report = try readingReport(large)
            Issue.record("Reading the codes back: \(report)")
        }
        let card = try #require(package.card)
        let png = try Data(contentsOf: card)
        let file = try Data(contentsOf: package.file)
        #expect(DesignPicture.file(in: png) == file)
        let small = try #require(QRCodeImage.upright(png, maxSide: 1_600))
        let chat = try #require(UIImage(cgImage: small).jpegData(compressionQuality: 0.7))
        #expect(DesignPicture.file(in: chat) == nil)
        for picture in [png, chat] {
            let back = try #require(WidgetQR.read(picture: picture)?.items.first?.design)
            #expect(DesignSharing.fingerprint(back) == DesignSharing.fingerprint(package.design))
        }
        // The picture through Files, and the picture of the widget alone.
        for url in [card, try #require(package.picture)] {
            let found = try #require(BulkImport.load(urls: [url]).shared.first?.design)
            #expect(DesignSharing.fingerprint(found) == DesignSharing.fingerprint(package.design))
        }
        if let export = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
            try? png.write(to: URL(fileURLWithPath: export).appendingPathComponent("share-card-parts.png"))
        }
        package.remove()
    }

    @Test func aPhotoTravelsOnlyInTheFileAndOnlyWhenWanted() async throws {
        let template = try #require(TemplateLibrary.all().first { spec in SavedDesign(name: "x", template: spec).imageLayer != nil })
        let photo = try #require(UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        }.jpegData(compressionQuality: 0.9))
        let design = SavedDesign(name: "Photo", template: template)
        let with = try await SharePackage.make(design, photo: photo, options: .init(includePhotos: true), language: "en")
        #expect(BulkImport.load(urls: [with.file]).shared.first?.image != nil && !with.missesPhoto)
        let without = try await SharePackage.make(design, photo: photo, options: .init(includePhotos: false), language: "en")
        #expect(BulkImport.load(urls: [without.file]).shared.first?.image == nil && without.missesPhoto)
        // The code first, the file later: the photo completes the design instead of adding a second one.
        let receiver = try model()
        let scanned = ImportCandidate(design: without.design, image: nil)
        let saved = try #require(try receiver.add([scanned]).first)
        let candidate = try #require(review([with.file], receiver).candidates.first)
        #expect(candidate.duplicate(in: receiver.designs)?.id == saved.id && candidate.completes(saved))
        try receiver.completePhoto(of: saved, with: try #require(candidate.image))
        #expect(receiver.designs.count == 1 && receiver.imageData(for: receiver.designs[0]) != nil)
        with.remove()
        without.remove()
    }

    @Test func picturesWithoutOurCodeGiveNothing() throws {
        let foreign = try #require(QRCodeImage.image("https://example.com/not-a-widget", side: 600))
        #expect(QRCodeImage.read(foreign) == ["https://example.com/not-a-widget"])
        #expect(!WidgetQR.isWidgetStudio("https://example.com/not-a-widget"))
        let blank = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).image { _ in }
        #expect(QRCodeImage.read(try #require(blank.cgImage)).isEmpty)
        #expect(QRCodeImage.upright(Data("not a picture".utf8)) == nil)
    }

    @Test func severalCodesInOnePictureAreAllFound() throws {
        let codes = try ["One", "Two"].map { try #require(QRCodeImage.image("WS1:\($0)", side: 400, maxModule: 10)) }
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 450)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 900, height: 450))
            for (index, code) in codes.enumerated() { UIImage(cgImage: code).draw(in: CGRect(x: 20 + index * 450, y: 20, width: 400, height: 400)) }
        }
        #expect(Set(QRCodeImage.read(try #require(picture.cgImage))) == ["WS1:One", "WS1:Two"])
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
