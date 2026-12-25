import Foundation
import Testing
@testable import WidgetKitCore

/// ADR-043: what a tap on a whole Lock Screen widget does.
struct WidgetTapTests {
    private func lockDesign(_ family: SpecFamily = .rectangular) throws -> SavedDesign {
        let template = try #require(TemplateLibrary.template(id: "mono.weather.forecast"))
        return SavedDesign.new(from: template, language: "en").moved(to: family)
    }

    private func url(_ design: SavedDesign) -> URL? {
        WidgetTap.url(for: design.spec, context: design.renderContext(language: "en", data: .sample(now: .now)))
    }

    @Test(arguments: [SpecFamily.circular, .rectangular, .inline])
    func opensAnApp(_ family: SpecFamily) throws {
        var design = try lockDesign(family)
        WidgetTap.set("open.deeplink", value: "whatsapp://", in: &design)
        #expect(DesignEditing.validate(design).isEmpty, "\(DesignEditing.validate(design))")
        #expect(WidgetTap.action(in: design.spec) == "open.deeplink")
        let link = try #require(url(design))
        #expect(link.host() == "action" && link.path() == "/open.deeplink")
        let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems
        #expect(items?.first { $0.name == "arg" }?.value == "whatsapp://")
        #expect(DesignRules.check(design.spec).findings.isEmpty)

        WidgetTap.set("calendar.open", in: &design)
        #expect(url(design)?.path() == "/calendar.open")
        #expect(design.spec.layers.filter { $0.content.typeName == "button" }.count == 1)
        WidgetTap.set(nil, in: &design)
        #expect(WidgetTap.button(in: design.spec) == nil && url(design) == nil)
    }

    @Test func theAppStaysWithTheOtherShapes() throws {
        var design = try lockDesign()
        WidgetTap.set("open.deeplink", value: "spotify://", in: &design)
        let circular = design.moved(to: .circular)
        #expect(WidgetTap.action(in: circular.spec) == "open.deeplink")
        for moved in [circular, design.moved(to: .inline), design.moved(to: nil)] {
            #expect(DesignEditing.validate(moved).isEmpty, "\(DesignEditing.validate(moved))")
        }
        #expect(url(design.moved(to: nil).moved(to: .rectangular)) != nil)
    }

    @Test func smallerButtonsStayOnTop() throws {
        var design = try lockDesign()
        design.spec.layers.append(Layer(frame: Frame(x: 4, y: 26, w: 44, h: 44), content: .button(ButtonLayer(action: .init(rawValue: "media.next")))))
        WidgetTap.set("media.open", in: &design)
        let actions = design.spec.layers.compactMap { layer -> String? in
            if case .button(let button) = layer.content { button.action.rawValue } else { nil }
        }
        #expect(actions == ["media.open", "media.next"])
    }

    @Test func onlySafeLinksAndUsefulActions() {
        #expect(AppLink.isAllowed("spotify://") && AppLink.isAllowed("https://example.com"))
        #expect(!AppLink.isAllowed("javascript:alert(1)") && !AppLink.isAllowed("file:///etc") && !AppLink.isAllowed("spotify"))
        #expect(AppLink.all.allSatisfy { AppLink.isAllowed($0.url) } && Set(AppLink.all.map(\.url)).count == AppLink.all.count)
        let inline = WidgetTap.actions(for: .inline).map(\.id)
        #expect(inline.contains("media.playPause") && !inline.contains("counter.increment"))
        #expect(WidgetTap.actions(for: .circular).map(\.id).contains("counter.increment"))
    }

    /// ADR-044: whatever the picker offers opens by itself; a Shortcut only when the user asks for one.
    @Test func nothingOfferedNeedsAShortcut() throws {
        for family in [SpecFamily.circular, .rectangular, .inline] {
            for action in WidgetTap.systemApps + WidgetTap.actions(for: family) where action.id != "shortcut.run" {
                #expect(action.support(on: .ios) == .native, "\(action.id) would open Shortcuts")
                #expect(ShortcutLinks.fallback(action: action.id, argument: nil) == nil)
            }
        }
        #expect(WidgetTap.systemApps.count == 9 && WidgetTap.systemApps.allSatisfy { !DirectActions.links(for: $0.id).isEmpty })
        var design = try lockDesign(.circular)
        WidgetTap.set("camera.open", in: &design)
        #expect(url(design)?.path() == "/camera.open")
        #expect(DirectActions.action(shortcutName: " Camera ") == "camera.open")
        #expect(DirectActions.action(shortcutName: "Wi-Fi") == nil && DirectActions.action(shortcutName: "Security camera") == nil)
    }

    /// A web link field still takes only web pages.
    @Test func webLinksStayWebLinks() throws {
        var design = try lockDesign()
        design.spec.fields.append(FieldSpec(key: "page", type: .url, label: "Page"))
        design.fieldValues["page"] = .plain("spotify://")
        #expect(!DesignEditing.validate(design).isEmpty)
    }
}
