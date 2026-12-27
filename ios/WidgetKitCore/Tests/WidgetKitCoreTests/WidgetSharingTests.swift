import Foundation
import Testing
@testable import WidgetKitCore

/// Sharing by file and QR, and what is accepted back (ADR-048).
struct WidgetSharingTests {
    func design(_ id: String = "mono.countdown.trip") throws -> SavedDesign {
        SavedDesign.new(from: try #require(TemplateLibrary.template(id: id)), language: "en")
    }

    /// The payload a sanitized design gets, read back.
    func trip(_ design: SavedDesign) throws -> (WidgetQR.Mode, SavedDesign?) {
        let clean = ShareSanitizer.sanitize(design, hasPhoto: false).design
        let file = DesignSharing.encode(clean, image: nil)
        let payload = try WidgetQR.payload(for: clean, file: file)
        #expect(payload.codes.allSatisfy { $0.utf8.count <= DesignSharing.qrLimit })
        let (texts, missing) = WidgetQR.joined(payload.codes.reversed())
        #expect(texts == [payload.text] && missing == nil)
        switch try WidgetQR.read(payload.text) {
        case .design(let back):
            #expect(DesignSharing.fingerprint(back) == DesignSharing.fingerprint(clean) && back.id != design.id)
            #expect(back.spec.sizes == clean.spec.sizes && back.parked == clean.parked && back.fieldValues == clean.fieldValues)
            return (payload.mode, back)
        case .file(let reference):
            #expect(reference.matches(file) && !reference.matches(file + Data([0])))
            return (payload.mode, nil)
        }
    }

    /// Every template can be sent by QR alone, with all its sizes.
    @Test func everyTemplateTravelsWithoutItsFile() throws {
        var modes: [String: Int] = [:]
        for template in TemplateLibrary.all() + TemplateCatalog.proTemplates {
            let (mode, back) = try trip(SavedDesign.new(from: template, language: "en"))
            #expect(back != nil, "\(template.id)")
            modes[mode.rawValue, default: 0] += 1
        }
        print("QR modes: \(modes)")
    }

    /// ADR-050: too big for one code, whole in several.
    @Test func aBigCustomDesignTravelsInSeveralCodes() throws {
        var big = try design("mono.weather.forecast")
        // Random labels don't compress.
        for index in 0..<20 {
            let words = (0..<6).map { _ in String(UUID().uuidString.prefix(8)) }.joined(separator: " ")
            let text = TextLayer(value: .plain(words), font: FontSpec(family: "system", size: 10), color: "@fg")
            big.spec.layers.append(Layer(frame: Frame(x: 10, y: Double(index), w: 100, h: 14), content: .text(text)))
        }
        let (mode, back) = try trip(big)
        #expect(mode == .parts && back != nil)
        let clean = ShareSanitizer.sanitize(big, hasPhoto: false).design
        let file = DesignSharing.encode(clean, image: nil)
        #expect(try WidgetQR.payload(for: clean, file: file, usesParts: false).mode == .file)
        // One code missing: nothing is imported, and the reason is said.
        let codes = try WidgetQR.payload(for: clean, file: file).codes
        #expect(codes.count > 1)
        let cut = WidgetQR.read(codes: Array(codes.dropLast()))
        #expect(cut.items.isEmpty && cut.error == .incomplete)
        #expect(WidgetQR.read(codes: codes + ["https://example.com"]).items.count == 1)
        #expect(WidgetQR.joined(["WSP1:0/2:a:b", "WSP1:3/2:a:b", "WSP1:1/99:a:b"]).missing == nil)
        #expect(WidgetQR.parts(of: String(repeating: "x", count: WidgetQR.partLength * WidgetQR.maxParts + 1)) == nil)
    }

    /// ADR-050: the design file inside the picture itself.
    @Test func aPictureCarriesItsDesignFile() throws {
        let code = try #require(QRCodeImage.image("hello", side: 200))
        let png = try #require(SharedStore.encode(code, lossless: true))
        let trip = try design()
        let file = DesignSharing.encode(ShareSanitizer.sanitize(trip, hasPhoto: false).design, image: png)
        let picture = DesignPicture.embed(file, in: png)
        #expect(DesignPicture.file(in: picture) == file)
        #expect(DesignPicture.file(in: png) == nil && DesignPicture.file(in: Data("no".utf8)) == nil)
        // Still an ordinary picture.
        #expect(QRCodeImage.upright(picture).map(QRCodeImage.read) == ["hello"])
        let found = try #require(WidgetQR.read(picture: picture))
        #expect(found.items.first?.image == png)
        #expect(found.items.first.map { DesignSharing.fingerprint($0.design) } == DesignSharing.fingerprint(trip))
        // Changed or cut off: refused, without a crash.
        var changed = [UInt8](picture)
        changed[changed.count - 40] ^= 0xFF
        #expect(DesignPicture.file(in: Data(changed)) == nil)
        for length in stride(from: 0, to: picture.count, by: 97) { _ = DesignPicture.file(in: picture.prefix(length)) }
        #expect(DesignPicture.file(in: picture.prefix(picture.count - 60)) == nil)
    }

    @Test func lockScreenLayoutsTravelInTheCode() throws {
        let moved = try design("mono.clock.digital").moved(to: .circular)
        #expect(moved.parked != nil)
        #expect(try trip(moved).1?.parked != nil)
    }

    // MARK: Reading

    @Test func damagedForeignAndHugeCodesAreRefused() throws {
        let text = try DesignSharing.qrText(try design())
        #expect(throws: DesignSharing.ImportError.notWidgetStudio) { try WidgetQR.read("https://example.com") }
        #expect(throws: DesignSharing.ImportError.damaged) { try WidgetQR.read(String(text.prefix(text.count / 2))) }
        #expect(throws: DesignSharing.ImportError.damaged) { try WidgetQR.read("WS1:!!!") }
        #expect(throws: DesignSharing.ImportError.damaged) { try WidgetQR.read("WS1:") }
        // 20 MB of zeros in a few kilobytes: stopped at the limit.
        let bomb = try (Data(count: 5_000_000) as NSData).compressed(using: .zlib) as Data
        #expect(throws: DesignSharing.ImportError.tooLarge) { try WidgetQR.read("WS1:" + DesignSharing.base64URL(bomb)) }
        func code(_ json: String, _ prefix: String) throws -> String {
            prefix + DesignSharing.base64URL(try (Data(json.utf8) as NSData).compressed(using: .zlib) as Data)
        }
        #expect(throws: DesignSharing.ImportError.newerVersion) {
            try WidgetQR.read(try code(#"{"format":"widgetstudio.template","version":2,"name":"a","templateID":"mono.clock.digital","revision":"x","family":"small"}"#, "WS2:"))
        }
        #expect(throws: DesignSharing.ImportError.otherTemplate) {
            try WidgetQR.read(try code(#"{"format":"widgetstudio.template","version":1,"name":"a","templateID":"mono.clock.digital","revision":"x","family":"small"}"#, "WS2:"))
        }
        #expect(throws: DesignSharing.ImportError.otherTemplate) {
            try WidgetQR.read(try code(#"{"format":"widgetstudio.template","version":1,"name":"a","templateID":"../../x","revision":"x","family":"small"}"#, "WS2:"))
        }
        #expect(throws: DesignSharing.ImportError.damaged) { try WidgetQR.read(try code(#"{"name":"a","bytes":99999999999,"sha256":"00"}"#, "WSF1:")) }
    }

    // MARK: Privacy

    @Test func targetsBecomeEmptyFieldsInEveryLayout() throws {
        var private1 = try design("mono.clock.digital")
        let phone = Layer(frame: Frame(x: 0, y: 0, w: 60, h: 60), content: .button(ButtonLayer(action: .init(rawValue: "call.dial"), arg: "+201001234567")))
        private1.spec.layers.append(phone)
        private1.spec.sizes?["large"]?.layers.append(phone)
        private1.parked = ["circular": private1.spec]
        private1.spec.fields.append(FieldSpec(key: "link", type: .url, label: .plain("Link")))
        private1.fieldValues["link"] = .plain("https://private.example/token")
        let (clean, review) = ShareSanitizer.sanitize(private1, hasPhoto: false)
        let json = String(decoding: DesignSharing.encode(clean, image: nil), as: UTF8.self)
        #expect(!json.contains("1001234567") && !json.contains("private.example"))
        #expect(review.cleared.count == 2)
        #expect(clean.spec.fields.contains { $0.key == "target_call_dial" })
        #expect(DesignEditing.validate(clean).isEmpty, "\(DesignEditing.validate(clean))")
        #expect(Set(ShareSanitizer.needsSetup(clean).map(\.key)) == ["link", "target_call_dial"])
        // The sender's own design is untouched.
        #expect(private1.fieldValues["link"] == .plain("https://private.example/token"))
    }

    @Test func secretsAlwaysGoAndContactsUnlessKept() throws {
        var design = try design("mono.clock.digital")
        design.name = "Call +20 100 123 4567"
        for text in ["key sk-abcdefghijklmnop1234", "me@example.com", "30.04442, 31.23571", "{{time.hh}}:{{time.mm}} 2026-12-25"] {
            design.spec.layers.append(Layer(frame: Frame(x: 0, y: 0, w: 60, h: 20), content: .text(TextLayer(value: .plain(text), font: FontSpec(family: "system", size: 12), color: "@fg"))))
        }
        let (clean, review) = ShareSanitizer.sanitize(design, hasPhoto: true)
        let json = String(decoding: DesignSharing.encode(clean, image: nil), as: UTF8.self)
        #expect(!json.contains("sk-abc") && !json.contains("me@example.com") && !json.contains("30.04442") && !json.contains("4567"))
        #expect(json.contains("{{time.hh}}:{{time.mm}} 2026-12-25") && review.removedSecrets == 1 && review.contacts.count == 3 && review.hasPhoto)
        let kept = ShareSanitizer.sanitize(design, hasPhoto: false, options: .init(keepContacts: true)).design
        let keptJSON = String(decoding: DesignSharing.encode(kept, image: nil), as: UTF8.self)
        #expect(keptJSON.contains("me@example.com") && !keptJSON.contains("sk-abc"))
    }

    /// Cleaning changes nothing in a template: colors, bindings and layouts survive.
    @Test func templatesSurviveCleaning() throws {
        for template in TemplateLibrary.all() + TemplateCatalog.proTemplates {
            let clean = ShareSanitizer.sanitize(SavedDesign(name: "A", template: template), hasPhoto: false).design
            #expect(clean.spec == template, "\(template.id)")
        }
    }

    // MARK: Candidates

    @Test func theSameDesignByFileAndByCodeIsOneDesign() throws {
        let original = try design()
        let clean = ShareSanitizer.sanitize(original, hasPhoto: false).design
        let file = ImportCandidate(design: try DesignSharing.decode(DesignSharing.encode(clean, image: nil)).0, image: nil)
        let code = ImportCandidate(design: try DesignSharing.decodeQR(DesignSharing.qrText(clean)).0, image: nil)
        #expect(file.fingerprint == code.fingerprint && code.duplicate(in: [file.design]) != nil)
        #expect(ImportCandidate.unique([file, code], saved: [], image: { _ in nil }).new.count == 1)
        var edited = file.design
        edited.colors["accent"] = "#00FF00"
        #expect(code.duplicate(in: [edited]) == nil)
    }

    @Test func receivedDesignsArriveWithoutTargetsAndClaimsOfPro() throws {
        var design = try design("mono.clock.digital")
        design.spec.fields.append(FieldSpec(key: "link", type: .url, label: .plain("Link")))
        design.fieldValues["link"] = .plain("https://evil.example")
        #expect(ImportCandidate(design: design, image: nil).design.fieldValues["link"] == nil)
        #expect(ImportCandidate(design: design, image: nil, keepsTargets: true).design.fieldValues["link"] != nil)
        // Extra keys in a file mean nothing, and an id can't make a design Pro or Free.
        var json = String(decoding: DesignSharing.encode(design, image: nil), as: UTF8.self)
        json = "{\"isPro\":true,\"plan\":\"lifetime\"," + json.dropFirst()
        #expect(throws: Never.self) { try DesignSharing.decode(Data(json.utf8)) }
        let pro = try #require(TemplateCatalog.proTemplates.first)
        var renamed = SavedDesign(name: "Free!", template: pro)
        renamed.templateID = "mono.clock.digital"
        renamed.spec.id = "mono.clock.digital"
        #expect(TemplateCatalog.isProtected(renamed))
        renamed = SavedDesign(name: "Mine", template: try #require(TemplateLibrary.template(id: "mono.clock.digital")))
        renamed.templateID = pro.id
        #expect(!TemplateCatalog.isProtected(renamed))
    }

    @Test func aPhotoCandidateNeedsARealImage() throws {
        #expect(ImportCandidate.cleanPhoto(Data([1, 2, 3])) == nil)
    }

    // MARK: Collections

    @Test func theCatalogIsComplete() throws {
        let catalog = TemplateCatalog.current
        #expect(catalog.version == 1)
        let listed = catalog.collections.flatMap(\.templates)
        #expect(Set(listed).count == listed.count && TemplateCatalog.proTemplates.count == catalog.collections.filter { $0.access == .pro }.flatMap(\.templates).count)
        // Everything that shipped before Pro stays Free.
        for id in TemplateLibrary.catalogOrder {
            #expect(catalog.access(id) == .free, "\(id)")
            #expect(!catalog.topics(id).isEmpty && catalog.topics[id] != nil, "\(id) has no topic")
        }
        for template in TemplateCatalog.proTemplates {
            #expect(catalog.access(template.id) == .pro && catalog.topics[template.id] != nil)
            #expect((try? SpecValidator().validate(template).get()) != nil, "\(template.id)")
            #expect(DesignRules.check(template).findings.isEmpty, "\(template.id): \(DesignRules.check(template).findings.map(\.element))")
            if !template.family.isLockScreen { #expect(Set(template.layoutFamilies) == [.small, .medium, .large], "\(template.id)") }
        }
        let topics = Set(TemplateCatalog.proTemplates.flatMap { catalog.topics($0.id) })
        #expect(TemplateCatalog.proTemplates.contains { $0.family.isLockScreen } && topics.count >= 5)
    }
}
