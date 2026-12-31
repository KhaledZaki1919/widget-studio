import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import WidgetKitCore

/// The walks of `scenarios.json` as pictures (ADR-059), as `WidgetScenarioTest.kt` does on Android: a layer whose reading changed
/// must change on the screen, whatever else moved, and the same readings must draw the same picture.
@Suite(.serialized)
struct ScenarioPictureTests {
    @MainActor
    private func draw(_ spec: WidgetSpec, _ context: RenderContext) throws -> CGImage {
        var context = context
        context.freezesLiveText = true
        let renderer = ImageRenderer(content: SpecView(spec: spec, context: context, drawsBackground: true)
            .environment(\.specActionButton) { _, _ in AnyView(Color.clear) }
            .frame(width: spec.family.canvas.width, height: spec.family.canvas.height))
        renderer.scale = 2
        return try #require(renderer.cgImage)
    }

    private func pixels(_ image: CGImage, _ box: CGRect? = nil) throws -> Data {
        let part = try #require(box.map { image.cropping(to: CGRect(x: $0.minX * 2, y: $0.minY * 2, width: $0.width * 2, height: $0.height * 2).integral) } ?? image)
        let context = try #require(CGContext(data: nil, width: part.width, height: part.height, bitsPerComponent: 8, bytesPerRow: part.width * 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        return Data(bytes: try #require(context.data), count: part.width * part.height * 4)
    }

    @Test @MainActor func whatChangedIsDrawnAgain() throws {
        RenderSnapshotTests.registerFonts()
        var compared = 0
        for scenario in try WidgetScenarioTests.scenarios() {
            let widget = try WidgetScenarioTests.design(scenario.design)
            var date = try #require(ISO8601DateFormatter().date(from: scenario.start))
            var states = WidgetStates()
            var drawn: [String: (shown: [[String]?], image: CGImage)] = [:]
            for (index, step) in scenario.steps.enumerated() {
                date.addTimeInterval(step.after ?? 0)
                let spec = step.size.map { widget.spec.layout(for: $0) } ?? widget.spec
                let language = step.language ?? "en"
                func context() -> RenderContext { WidgetScenarioTests.context(states, date, language, widget) }
                if let tap = step.tap {
                    for _ in 0..<(step.times ?? 1) { try WidgetScenarioTests.press(tap, spec, context(), &states) }
                }
                let now = (shown: WidgetScenarioTests.shown(spec, context()), image: try draw(spec, context()))
                let key = "\(spec.family.rawValue).\(language)"
                defer { drawn[key] = now }
                guard let before = drawn[key] else { continue }
                let at = "\(scenario.id), step \(index + 1)"
                if before.shown == now.shown {
                    #expect(try pixels(before.image) == pixels(now.image), "\(at): the same readings drew another picture")
                    continue
                }
                for (number, layer) in spec.layers.enumerated() where before.shown[number] != now.shown[number] {
                    var box = CGRect(x: layer.frame.x, y: layer.frame.y, width: layer.frame.w, height: layer.frame.h)
                    if language == "ar", layer.mirror == true { box.origin.x = spec.family.canvas.width - box.maxX }
                    #expect(try pixels(before.image, box) != pixels(now.image, box),
                            "\(at): layer \(number) froze at \(before.shown[number] ?? []) → \(now.shown[number] ?? [])")
                    compared += 1
                }
            }
        }
        #expect(compared > 40, "only \(compared) changes were compared")
    }

    /// Every design, size, language and theme, empty and after each button; and each Lock Screen layout it can move to.
    @Test @MainActor func everyLayoutDraws() throws {
        RenderSnapshotTests.registerFonts()
        let files = try FileManager.default.contentsOfDirectory(at: WidgetScenarioTests.folder.appendingPathComponent("designs"), includingPropertiesForKeys: nil)
        let date = Date(timeIntervalSince1970: 1_792_580_700)
        for file in files.sorted(by: { $0.path < $1.path }) {
            let name = file.deletingPathExtension().lastPathComponent
            let widget = try WidgetScenarioTests.design(name)
            for family in widget.spec.layoutFamilies.sorted(by: { $0.rawValue < $1.rawValue }) {
                for language in ["ar", "en"] {
                    for theme in SpecTheme.allCases {
                        var spec = widget.spec.layout(for: family)
                        spec.theme = theme
                        let empty = WidgetStates()
                        let start = try draw(spec, WidgetScenarioTests.context(empty, date, language, widget))
                        try RenderSnapshotTests.write(start, "interactive/designs/\(name).\(family.rawValue).\(language).\(theme.rawValue).png")
                        // Pressed until every counter stands: the picture can't stay as it was.
                        var states = empty
                        for button in spec.layers.compactMap({ layer -> ButtonLayer? in if case .button(let button) = layer.content { button } else { nil } })
                        where button.action.rawValue == "state.run" {
                            states.run(StateTap(scope: "mine", variables: spec.state ?? [], run: button.arg ?? ""), at: date, zone: WidgetScenarioTests.zone)
                        }
                        if states != empty, WidgetScenarioTests.shown(spec, WidgetScenarioTests.context(states, date, language, widget))
                            != WidgetScenarioTests.shown(spec, WidgetScenarioTests.context(empty, date, language, widget)) {
                            let after = try draw(spec, WidgetScenarioTests.context(states, date, language, widget))
                            #expect(try pixels(start) != pixels(after), "\(name) \(family) \(language) \(theme) didn't change")
                            try RenderSnapshotTests.write(after, "interactive/designs/\(name).\(family.rawValue).\(language).\(theme.rawValue).pressed.png")
                        }
                    }
                }
            }
            var saved = SavedDesign(name: name, template: widget.spec, colors: widget.colors)
            saved.parked = widget.parked
            for family in [SpecFamily.circular, .rectangular, .inline] {
                let lock = saved.moved(to: family).spec
                #expect(lock.state == widget.spec.state, "\(name) \(family) lost its variables")
                if case .failure(let error) = SpecValidator().validate(lock) { Issue.record("\(name) \(family): \(error.issues)") }
                for language in ["ar", "en"] {
                    let image = try draw(lock, WidgetScenarioTests.context(WidgetStates(), date, language, widget))
                    #expect(try pixels(image).contains { $0 != 0 }, "\(name) \(family) \(language) is empty")
                    try RenderSnapshotTests.write(image, "interactive/lock/\(name).\(family.rawValue).\(language).png")
                }
            }
        }
    }
}
