import CoreGraphics
import Foundation
import Testing
@testable import WidgetKitCore

/// Trackers made by a real model (ADR-059, ADR-061): from an image, from Arabic and English words, and by changing a saved one.
/// Part of the manual **AI eval** workflow only (`cases` = `trackers`, or names from the list). Every widget is pressed
/// afterwards, button by button. The specs are part of the test log, so a failure can be read where it is reported.
extension AIEvalTests {
    struct TrackerCase {
        enum Source { case image, words, edit }
        let name: String
        let source: Source
        let size: SizeChoice
        let language: String
        let words: String
        /// Rows or counters the words ask for: at least this many different taps.
        let taps: Int
        /// The words ask for the days before today.
        var history = true
        /// ADR-068: live data instead of a tracker, and whether the words ask for a refresh button.
        var refresh: Bool?
    }

    private struct Made {
        let spec: WidgetSpec
        let colors: [String: String]
        let attempts: Int
    }

    static let trackerCases = [
        // The owner's demo: an image and this sentence.
        TrackerCase(name: "tracker-image-ar", source: .image, size: .large, language: "ar",
                    words: "عايز أتابع شرب المياه والمشي والقراية والنوم بدري، وكل يوم أعرف فاضلي كام وآخر ست أيام", taps: 4),
        TrackerCase(name: "tracker-words-ar", source: .words, size: .large, language: "ar",
                    words: "عايز أتابع شرب المياه والمشي والقراية والنوم بدري، وكل يوم أعرف فاضلي كام وآخر ست أيام", taps: 4),
        TrackerCase(name: "tracker-words-en", source: .words, size: .medium, language: "en",
                    words: "Count my water: 8 cups a day, a button to add one and one to take one back, how many are left, and the last seven days.", taps: 2),
        TrackerCase(name: "tracker-edit-ar", source: .edit, size: .auto, language: "ar",
                    words: "خلي الهدف ١٠ أكواب بدل ٨، وغيّر اللون للأخضر", taps: 2, history: false),
        // AI-02 and AI-05 (`cases` = `live`): drawn with three batteries afterwards.
        TrackerCase(name: "live-charging-ar", source: .words, size: .small, language: "ar",
                    words: "عايز ويدجت للبطارية: النسبة كبيرة وحواليها دايرة، وعلامة تبان بس وهو بيشحن، وآخر تحديث الساعة كام، وزرار تحديث", taps: 0, refresh: true),
        TrackerCase(name: "live-battery-en", source: .words, size: .medium, language: "en",
                    words: "A calm battery widget: the level in big numbers, a bar, and whether it's charging, full or on battery.", taps: 0, refresh: false),
    ]

    @MainActor
    func trackers(_ cases: [TrackerCase], kind: AIProviderKind, key: String, models: [String], output: URL) async throws {
        let model = try #require(models.first)
        // Free models only: this never spends the owner's money.
        let free = kind == .gemini ? model.contains("flash-lite") : kind == .openrouter && (model.hasSuffix(":free") || model == "openrouter/free")
        try #require(free && models.count == 1, "\(model) isn't on the list of free models")
        let keys = AIKeyStore(storage: MemoryKeyStorage())
        try keys.save(key, for: kind)
        let defaults = testDefaults()
        AISettings(provider: kind, models: [kind.rawValue: model]).save(to: defaults)
        let provider = RecordingProvider(real: kind.makeProvider(apiKey: key))
        let service = AIService(keyStore: keys, defaults: defaults, provider: provider)
        service.structuredFirst = false
        let generator = WidgetGenerator(service: service)
        let water = try WidgetScenarioTests.design("water")
        var lines = ["# Trackers", "", "`\(model)` · prompt `\(WidgetPrompt.version)`", "", "| Case | Replies | Buttons | Result |", "|---|---|---|---|"]
        var failed: [String] = []
        for item in cases {
            print("=== \(item.name): \(item.words)")
            await provider.start()
            do {
                let widget: Made
                switch item.source {
                case .edit:
                    let saved = SavedDesign(name: "Water", template: water.spec, colors: water.colors)
                    let revision = try await generator.revise(saved, wish: item.words)
                    #expect(revision.design.id == saved.id)
                    #expect(revision.lost.isEmpty, "\(item.name): the record of \(revision.lost) would be lost")
                    print("changes: \(revision.changes)")
                    widget = Made(spec: revision.design.spec, colors: revision.design.colors, attempts: await provider.replies.count)
                case .image, .words:
                    var image: PreparedImage?
                    if item.source == .image {
                        let reference = try WidgetScenarioTests.design("daily-habits")
                        let drawn = try #require(SpecSnapshot.render(reference.spec, colors: reference.colors, language: item.language))
                        image = try #require(AIImage.prepare(image: drawn))
                    }
                    let mode: GenerationMode = item.source == .image ? .recreate : .describe
                    // The app reviews what was made from an image by default (ADR-042): a run without it leaves out the last step of that flow.
                    var review: SpecRenderer?
                    if image != nil, environment["AI_EVAL_REVIEW"] == "1" {
                        review = { spec, colors in
                            await MainActor.run { () -> PreparedImage? in
                                guard let image = SpecSnapshot.render(spec, colors: colors, language: "en") else { return nil }
                                return AIImage.prepare(image: image)
                            }
                        }
                    }
                    let made = try await generator.generate(image: image, options: GenerationOptions(mode: mode, size: item.size, instructions: item.words), review: review)
                    print("REVIEW \(item.name) \(review == nil ? "off" : made.reviewed ? "taken: \(made.differences)" : "not taken")")
                    widget = Made(spec: made.spec, colors: made.colors, attempts: made.attempts)
                }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                let spec = try encoder.encode(widget.spec)
                try spec.write(to: output.appendingPathComponent("\(item.name).json"))
                print("SPEC \(item.name) " + String(decoding: spec, as: UTF8.self))
                print("COLORS \(item.name) " + String(decoding: try encoder.encode(widget.colors), as: UTF8.self))
                if let picture = SpecSnapshot.render(widget.spec, colors: widget.colors, language: item.language) {
                    try png(picture).write(to: output.appendingPathComponent("\(item.name).png"))
                }
                let (buttons, problems) = item.refresh.map { Self.live(widget.spec, language: item.language, refresh: $0) }
                    ?? TrackerPress.pressed(widget.spec, language: item.language, taps: item.taps, history: item.history)
                lines.append("| \(item.name) | \(widget.attempts) | \(buttons) | \(problems.isEmpty ? "works" : problems.joined(separator: "; ")) |")
                if !problems.isEmpty { failed.append("\(item.name): \(problems.joined(separator: "; "))") }
            } catch {
                lines.append("| \(item.name) | | | failed: \(error) |")
                failed.append("\(item.name): \(error)")
                if let diagnostic = AIDiagnosticsStore.load(from: defaults) { print(diagnostic.report()) }
            }
            for (index, reply) in await provider.replies.enumerated() {
                try reply.write(to: output.appendingPathComponent("\(item.name).reply\(index + 1).json"), atomically: true, encoding: .utf8)
                print("REPLY \(item.name) \(index + 1) " + reply.replacingOccurrences(of: "\n", with: " "))
            }
            try await Task.sleep(nanoseconds: UInt64((Double(environment["AI_EVAL_PAUSE"] ?? "") ?? 8) * 1_000_000_000))
        }
        print(lines.joined(separator: "\n"))
        try lines.joined(separator: "\n").write(to: output.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
        #expect(failed.isEmpty, "\(failed.joined(separator: "\n"))")
    }

    /// Follows the battery, and refreshes when that was asked for and only then.
    static func live(_ spec: WidgetSpec, language: String, refresh: Bool) -> (Int, [String]) {
        let buttons = LiveWidgetsTests.refreshButtons(spec).count
        var problems = LiveWidgetsTests.problems(spec, language: language)
        if refresh, buttons != 1 { problems.append("\(buttons) refresh buttons, one was asked for") }
        if !refresh, buttons > 0 { problems.append("a refresh button nobody asked for") }
        return (buttons, problems)
    }
}

/// The real provider, keeping what it answered, so a refused reply can be read and turned into a test. A busy free model is asked
/// again twice, half a minute apart.
private actor RecordingProvider: AIProvider {
    nonisolated let real: AIProvider
    nonisolated var kind: AIProviderKind { real.kind }
    private(set) var replies: [String] = []

    init(real: AIProvider) { self.real = real }

    func start() { replies = [] }

    func complete(_ request: AIRequest, model: String, structured: Bool) async throws -> AIResponse {
        for pause in [30, 45, 0] {
            do {
                let response = try await real.complete(request, model: model, structured: structured)
                replies.append(response.text)
                return response
            } catch AIError.busy where pause > 0 {
                try await Task.sleep(nanoseconds: UInt64(pause) * 1_000_000_000)
            }
        }
        throw AIError.busy
    }

    func listModels() async throws -> [String] { try await real.listModels() }
}
