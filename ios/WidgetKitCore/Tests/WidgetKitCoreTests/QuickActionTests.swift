import Foundation
import Testing
@testable import WidgetKitCore

/// A widget's button in Control Center, on the Action Button and in Shortcuts (ADR-063): the same store, the same limits.
struct QuickActionTests {
    private func design(_ name: String) throws -> SavedDesign { try WidgetScenarioTests.design(name).design(language: "en") }

    @Test func buttonsAreOfferedByTheirLabels() throws {
        let water = try design("water"), habits = try design("daily-habits"), six = try design("six-habits")
        let all = QuickActions.all(in: [water, habits, six], language: "en")
        #expect(all.filter { $0.designID == water.id }.map(\.run) == ["cups -= 1", "cups += 1"])
        #expect(all.filter { $0.designID == habits.id }.map { $0.title.resolved(language: "ar") } == ["المياه", "المشي", "القراية", "النوم بدري"])
        #expect(all.filter { $0.designID == six.id }.count == 6, "turning a page is not offered")
        #expect(all.first { $0.run == "toggle walk" }?.symbol == "checkmark.circle.fill")
    }

    @Test func aPressHereAndInTheWidgetCountTogether() throws {
        let cache = DataCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var water = try design("water")
        let action = try #require(QuickActions.all(in: [water], language: "en").first { $0.run == "cups += 1" })
        #expect(QuickActions.load(cache) == nil)
        try QuickActions.save(action, cache)
        #expect(QuickActions.load(cache) == action)
        for _ in 0..<2 { #expect(try QuickActions.run(action, designs: [water], cache: cache, zone: WidgetScenarioTests.zone)) }
        // The widget's own button, from its payload.
        let tap = StateTap(scope: water.stateScope, variables: water.spec.state ?? [], run: "cups += 1")
        _ = try cache.modify(WidgetStates.cacheName, initial: WidgetStates()) { $0.run(tap, zone: WidgetScenarioTests.zone) }
        let states = WidgetStates.load(cache)
        let status = try #require(QuickActions.status(of: action, in: [water], states: states, language: "ar", zone: WidgetScenarioTests.zone))
        #expect(status.value == "3 / 8" && status.title == "زوّد كوب" && !status.isOn)
        for _ in 0..<30 { try QuickActions.run(action, designs: [water], cache: cache, zone: WidgetScenarioTests.zone) }
        #expect(QuickActions.status(of: action, in: [water], states: WidgetStates.load(cache), language: "en", zone: WidgetScenarioTests.zone)?.value == "20 / 8", "the widget's limit holds")
        // The button was changed in the editor, or the design deleted: nothing runs.
        water.spec.layers.removeAll { if case .button = $0.content { true } else { false } }
        water.spec.sizes = nil
        #expect(try !QuickActions.run(action, designs: [water], cache: cache) && !QuickActions.run(action, designs: [], cache: cache))
        try QuickActions.save(nil, cache)
        #expect(QuickActions.load(cache) == nil)
    }
}
