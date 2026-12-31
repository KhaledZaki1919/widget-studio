import Foundation
import Testing
@testable import WidgetKitCore

/// Making a widget from words alone, and changing a saved one by words (ADR-061). No network: the replies are written here.
struct DesignRevisionTests {
    private func design(_ name: String) throws -> SavedDesign {
        let widget = try WidgetScenarioTests.design(name)
        return widget.design(language: "ar")
    }

    private func generator(_ replies: [String]) -> (WidgetGenerator, ScriptedProvider) {
        let provider = ScriptedProvider(replies.map { .success($0) })
        return (WidgetGenerator(service: AIService(keyStore: AIKeyStore(storage: MemoryKeyStorage()), defaults: testDefaults(), provider: provider)), provider)
    }

    /// What the model was sent, as an object to edit into a reply.
    private func sent(_ design: SavedDesign, _ edit: (inout [String: JSONValue]) -> Void) throws -> String {
        guard case .object(var object) = design.writtenForRevision else { throw AIValidationError("not an object") }
        edit(&object)
        return JSONValue.object(object).jsonString()
    }

    private func parsed(_ spec: WidgetSpec, _ colors: [String: String] = [:]) -> AIWidgetParser.Parsed {
        AIWidgetParser.Parsed(spec: spec, colors: colors, layout: .clean, autoWired: [], reply: "")
    }

    private func replacing(_ text: String, _ old: String, _ new: String) throws -> String {
        try #require(text.contains(old), "\(old) is not in the reply")
        return text.replacingOccurrences(of: old, with: new)
    }

    @Test func wordsAloneMakeAWidget() async throws {
        let wish = "عايز أتابع شرب المياه والمشي والقراية والنوم بدري، وكل يوم أعرف فاضلي كام وآخر ست أيام"
        let reply = try String(contentsOf: WidgetScenarioTests.folder.appendingPathComponent("designs/daily-habits.json"), encoding: .utf8)
        let (generator, provider) = generator([reply])
        let result = try await generator.generate(image: nil, options: GenerationOptions(mode: .describe, size: .large, instructions: wish))
        let request = try #require(provider.requests.first).request
        #expect(request.images.isEmpty)
        #expect(request.userText.contains(wish) && request.userText.contains("there is no image"))
        #expect(!request.userText.contains("inside the image"))
        #expect(result.spec.state?.count == 6)
        #expect(result.attempts == 1)
    }

    /// What the UI test gets for its description works and needs no second answer.
    @Test func theStubTrackerWorks() throws {
        let words = "Count my water, 8 cups a day, how many are left"
        let widget = try AIWidgetParser.parseWidget(UITestingAIProvider.trackerSpec, options: GenerationOptions(mode: .describe, instructions: words), id: "gen.stub")
        #expect(TrackerPress.pressed(widget.spec, language: "en", taps: 2, history: false).problems.isEmpty)
    }

    /// A long request keeps its end; an image's extra wishes stay short.
    @Test func longDescriptionsFit() {
        let long = String(repeating: "كوب ", count: 200) + "النهاية"
        #expect(WidgetPrompt.userText(options: GenerationOptions(mode: .describe, instructions: long), imageWidth: 0, imageHeight: 0).contains("النهاية"))
        #expect(!WidgetPrompt.userText(options: GenerationOptions(instructions: long), imageWidth: 100, imageHeight: 100).contains("النهاية"))
    }

    /// Up to three repairs for a tracker, each told what is wrong; the fourth broken reply is an error, not a widget.
    @Test func brokenRepliesAreRepairedThreeTimes() async throws {
        let good = try String(contentsOf: WidgetScenarioTests.folder.appendingPathComponent("designs/water.json"), encoding: .utf8)
        let bad = try replacing(good, "\"arg\": \"cups += 1\"", "\"arg\": \"cups =+ 1\"")
        let options = GenerationOptions(mode: .describe, size: .small, instructions: "water")
        let (fixed, provider) = generator([bad, bad, bad, good])
        let result = try await fixed.generate(image: nil, options: options)
        #expect(result.attempts == 4)
        let repair = try #require(provider.requests.last).request.userText
        #expect(repair.contains("layers[") && repair.contains("arg") && repair.contains("Preserve working layers"))
        let (failed, _) = generator([bad, bad, bad, bad, good])
        await #expect(throws: AIError.self) { try await failed.generate(image: nil, options: options) }
    }

    @Test func aNewGoalAndNameKeepTheHistory() async throws {
        var saved = try design("daily-habits")
        saved.spec.fields.append(FieldSpec(key: "link", type: .url, label: .plain("Link"), default: nil))
        saved.fieldValues = ["readName": .plain("كتاب الليل"), "link": .plain("https://example.com/private")]
        let reply = try sent(saved) { object in
            object["differences"] = ["غيّرت اسم المشي إلى المشي ساعة"]
        }
        let changed = try replacing(reply, "\"المشي\"", "\"المشي ساعة\"")
        let (generator, provider) = generator([changed])
        let revision = try await generator.revise(saved, wish: "غيّر المشي لـ المشي ساعة")
        let text = try #require(provider.requests.first).request.userText
        #expect(text.contains("<current_spec>") && text.contains("غيّر المشي") && text.contains("كتاب الليل"))
        #expect(!text.contains("example.com"), "links never leave the device")
        #expect(revision.changes == ["غيّرت اسم المشي إلى المشي ساعة"])
        #expect(revision.lost.isEmpty)
        #expect(revision.design.id == saved.id && revision.design.stateScope == saved.stateScope)
        #expect(revision.design.fieldValues["walkName"]?.resolved(language: "ar") == "المشي ساعة")
        #expect(revision.design.fieldValues["readName"] == .plain("كتاب الليل") && revision.design.fieldValues["link"] == .plain("https://example.com/private"))
        #expect(revision.design.spec.layoutFamilies == saved.spec.layoutFamilies)
        #expect(DesignEditing.validate(revision.design).isEmpty)
        #expect(revision.design.parked == saved.parked)
    }

    @Test func aRemovedHabitIsNamedBeforeItIsLost() throws {
        let saved = try design("water-coffee")
        let water = try design("water")
        var spec = water.spec
        spec.state = [StateVariable(key: "water", min: 0, max: 20, reset: .weekly, goal: 8)]
        let revision = saved.revised(by: parsed(spec), changes: [], model: "m")
        #expect(revision.lost == ["water", "coffee"], "weekly water no longer shows its days, coffee is gone")
        #expect(StateVariable.lost(from: saved.spec.state ?? [], to: saved.spec.state ?? []).isEmpty)
    }

    /// A size the model forgot stays, unless it shows something the change removed.
    @Test func forgottenSizesStay() throws {
        let saved = try design("water")
        var spec = saved.spec
        spec.sizes = nil
        let revision = saved.revised(by: parsed(spec, ["accent": "#FF0000"]), changes: [], model: "m")
        #expect(revision.kept == [.medium])
        #expect(revision.design.spec.layout(for: .medium).layers == saved.spec.layout(for: .medium).layers)
        #expect(revision.design.colors["accent"] == "#FF0000" && revision.design.colors["bg"] == saved.colors["bg"])
        spec.state = []
        #expect(saved.revised(by: parsed(spec), changes: [], model: "m").kept.isEmpty)
    }

    /// Without a key: the same request for another AI, and its answer through the same checks.
    @Test func anotherAICanDoBoth() throws {
        let words = ExternalAI.instructions(options: GenerationOptions(mode: .describe, instructions: "متابع مياه هدفه ٨"))
        #expect(words.contains("متابع مياه هدفه ٨") && words.contains("there is no image") && !words.contains("The user attached an image"))
        #expect(ExternalAI.instructions(options: GenerationOptions()).contains("The user attached an image"))
        let saved = try design("water")
        let request = ExternalAI.revisionRequest(design: saved, wish: "خلي الهدف ١٠")
        #expect(request.contains("خلي الهدف ١٠") && request.contains("<current_spec>") && !request.contains(saved.id))
        let reply = "Here it is:\n```json\n" + (try replacing(sent(saved) { $0["differences"] = ["الهدف بقى ١٠"] }, "\"goal\":8", "\"goal\":10")) + "\n```"
        let revision = try ExternalAI.revision(of: saved, from: reply)
        #expect(revision.design.spec.state?.first?.goal == 10 && revision.changes == ["الهدف بقى ١٠"] && revision.lost.isEmpty)
        #expect(throws: ExternalAI.ImportError.noJSON) { try ExternalAI.revision(of: saved, from: "no") }
        #expect(throws: ExternalAI.ImportError.self) { try ExternalAI.revision(of: saved, from: reply.replacingOccurrences(of: "cups += 1", with: "cups =+ 1")) }
    }
}
