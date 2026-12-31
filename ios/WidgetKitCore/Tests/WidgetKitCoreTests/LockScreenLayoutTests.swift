import Foundation
import Testing
@testable import WidgetKitCore

/// ADR-042: a design moves between the Home and Lock Screen from the editor.
struct LockScreenLayoutTests {
    static let homeTemplates = TemplateLibrary.all().filter { !$0.family.isLockScreen }

    @Test(arguments: [SpecFamily.circular, .rectangular, .inline])
    func everyHomeTemplateBecomesAValidLockScreenWidget(_ family: SpecFamily) {
        #expect(!Self.homeTemplates.isEmpty)
        for template in Self.homeTemplates {
            let design = SavedDesign.new(from: template, language: "en").moved(to: family)
            #expect(design.spec.family == family && design.spec.sizes == nil)
            #expect(DesignEditing.validate(design).isEmpty, "\(template.id) \(family): \(DesignEditing.validate(design))")
            #expect(SpecLayout.overlapping(in: design.spec.layers).isEmpty, "\(template.id) \(family) overlaps")
            let findings = DesignRules.check(design.spec).findings
            #expect(findings.isEmpty, "\(template.id) \(family): \(findings.map { "\($0.rule) \($0.element)" })")
            if family == .inline {
                let texts = design.spec.layers.filter { if case .text = $0.content { true } else { false } }
                let icons = design.spec.layers.filter { if case .icon = $0.content { true } else { false } }
                #expect(texts.allSatisfy { $0.frame == texts.first?.frame } && icons.allSatisfy { $0.frame == icons.first?.frame })
            }
        }
    }

    @Test func movingBackRestoresTheHomeLayout() throws {
        let template = try #require(TemplateLibrary.template(id: "mono.weather.forecast"))
        let home = SavedDesign.new(from: template, language: "en")
        let lock = home.moved(to: .rectangular)
        #expect(lock.homeFamily == template.family)
        // An untouched Lock Screen layout leaves nothing behind.
        #expect(lock.moved(to: nil) == home)
        #expect(lock.moved(to: .circular).moved(to: nil) == home)

        // An edited one is kept.
        var edited = lock
        edited.spec.layers.removeLast()
        let back = edited.moved(to: nil)
        #expect(back.spec == template)
        #expect(back.moved(to: .rectangular).spec == edited.spec)
    }

    @Test func aFieldAddedOnTheLockScreenKeepsItsValue() throws {
        let template = try #require(TemplateLibrary.template(id: "mono.weather.forecast"))
        var lock = SavedDesign.new(from: template, language: "en").moved(to: .rectangular)
        lock.spec.fields.append(FieldSpec(key: "added", type: .text, label: "Added"))
        lock.fieldValues["added"] = "x"
        #expect(DesignEditing.validate(lock.moved(to: nil)).isEmpty)
    }

    @Test func lockScreenDesignsGetAHomeLayout() throws {
        for template in TemplateLibrary.all() where template.family.isLockScreen {
            let home = SavedDesign.new(from: template, language: "ar").moved(to: nil)
            #expect(!home.spec.family.isLockScreen)
            #expect(DesignEditing.validate(home).isEmpty, "\(template.id): \(DesignEditing.validate(home))")
            #expect(home.moved(to: template.family).spec == template)
        }
    }

    /// A button on the Lock Screen always has its number beside it (ADR-065).
    @Test func countersKeepTheirNumber() throws {
        for (name, keeps, text) in [("weather-water", ["cups -= 1", "cups += 1"], "cups"), ("water-coffee", nil, nil), ("daily-habits", nil, nil), ("water", ["cups -= 1", "cups += 1"], "cups")] as [(String, [String]?, String?)] {
            let widget = try WidgetScenarioTests.design(name)
            let design = SavedDesign(name: name, template: widget.spec, colors: widget.colors)
            for family in [SpecFamily.circular, .rectangular, .inline] {
                let lock = LockScreenLayout.make(from: design.spec, family: family)
                #expect(StateCheck.deadButtons(in: lock).isEmpty, "\(name) \(family)")
                guard family == .rectangular else { continue }
                let runs = lock.layers.compactMap { layer -> String? in if case .button(let button) = layer.content { button.arg } else { nil } }
                #expect(!runs.isEmpty, "\(name) lost its buttons")
                if let keeps { #expect(runs == keeps, "\(name)") }
                if let text { #expect(DataRequirements.bindingNames(in: lock).contains("state.\(text)"), "\(name)") }
            }
        }
    }

    @Test func contentStaysLive() throws {
        func layers(_ id: String, _ family: SpecFamily) throws -> [Layer] {
            SavedDesign.new(from: try #require(TemplateLibrary.template(id: id)), language: "en").moved(to: family).spec.layers
        }
        // The battery keeps its level and symbol, the clock its hands, the player its buttons.
        let battery = try layers("mono.battery.gauge", .circular)
        #expect(battery.contains { if case .ring(let ring) = $0.content { ring.progress == "{{battery.level}}" } else { false } })
        #expect(try layers("mono.clock.analog", .circular).contains { if case .analogClock = $0.content { true } else { false } })
        let player = try layers("mono.media.player", .rectangular).compactMap { layer -> String? in
            if case .button(let button) = layer.content { button.action.rawValue } else { nil }
        }
        #expect(Set(player) == ["media.previous", "media.playPause", "media.next"])
    }

    @Test func parkedLayoutsTravelInAFileAndAQRButLogosOnlyInAFile() throws {
        let template = try #require(TemplateLibrary.template(id: "mono.clock.digital"))
        var design = SavedDesign.new(from: template, language: "en").moved(to: .rectangular)
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="))
        design.logos = ["app": try #require(SavedDesign.logoData(from: png)), "bad": Data([1, 2])]
        let (copy, _) = try DesignSharing.decode(DesignSharing.encode(design, image: nil))
        #expect(copy.parked == design.parked && copy.parked?["home"] == template)
        #expect(copy.logos?.keys.sorted() == ["app"])
        #expect(copy.renderContext(language: "en", data: DataSnapshot()).images["app.app.icon"] != nil)
        let (scanned, _) = try DesignSharing.decodeQR(DesignSharing.qrText(design))
        #expect(scanned.parked == design.parked && scanned.logos == nil && scanned.spec == design.spec)
    }

    @Test func logoLetters() {
        #expect(AppMonogram.letter(app: "com.spotify.music") == "S")
        #expect(AppMonogram.letter(app: "Netflix") == "N")
        #expect(AppMonogram.letter(app: nil) == nil && AppMonogram.letter(app: "") == nil)
    }
}
