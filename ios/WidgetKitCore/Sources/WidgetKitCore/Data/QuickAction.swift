import Foundation

/// One button of a saved design, offered outside its widget: in Control Center, on the Action Button and in Shortcuts
/// (ADR-063). It names the design and the command; the values, the limits and the store are the widget's own, so a press
/// here and a press there count together.
public struct QuickAction: Codable, Sendable, Equatable, Identifiable {
    public var designID: String
    public var run: String
    /// What it says: the button's label.
    public var title: LocalizedText
    /// The design's name, for lists.
    public var design: String
    /// An SF Symbol.
    public var symbol: String

    public var id: String { designID + "|" + run }
}

/// What a control shows now.
public struct QuickActionStatus: Sendable, Equatable {
    public var title: String
    /// "3 / 8", "5:00", a chosen name; empty for a simple check.
    public var value: String
    public var symbol: String
    /// Done, or running.
    public var isOn: Bool

    public init(title: String, value: String, symbol: String, isOn: Bool) {
        self.title = title
        self.value = value
        self.symbol = symbol
        self.isOn = isOn
    }
}

public enum QuickActions {
    /// The chosen action's place in `DataCache`.
    public static let cacheName = "quick-action"

    public static func load(_ cache: DataCache = DataCache()) -> QuickAction? { cache.read(QuickAction.self, cacheName) }

    public static func save(_ action: QuickAction?, _ cache: DataCache = DataCache()) throws {
        if let action { try cache.write(action, cacheName) } else { cache.remove(cacheName) }
    }

    /// Every button that can be offered, once each, by design.
    public static func all(in designs: [SavedDesign], language: String) -> [QuickAction] {
        designs.flatMap { design -> [QuickAction] in
            var seen = Set<String>()
            return design.spec.allLayouts.flatMap(\.layers).compactMap { layer -> QuickAction? in
                guard case .button(let button) = layer.content, button.action.rawValue == "state.run", let run = button.arg,
                      let program = StateProgram(run), !turnsPages(program, design), seen.insert(run).inserted else { return nil }
                func text(_ code: String) -> String {
                    let resolver = BindingResolver(spec: design.spec, context: RenderContext(language: code, fieldValues: design.fieldValues))
                    return button.label.map { resolver.render($0.resolved(language: code)) } ?? run
                }
                return QuickAction(designID: design.id, run: run, title: .localized(en: text("en"), ar: text("ar")), design: design.name,
                                   symbol: symbol(program, design))
            }
        }
    }

    /// Paging a widget means nothing away from it.
    private static func turnsPages(_ program: StateProgram, _ design: SavedDesign) -> Bool {
        program.targets.allSatisfy { key in
            guard design.spec.state?.first(where: { $0.key == key })?.kind == .choice else { return false }
            return design.spec.allLayouts.flatMap(\.layers).contains { layer in
                guard case .button = layer.content else { return false }
                return layer.when.map { Bindings.names(in: $0).contains("state.\(key)") } ?? false
            }
        } && !program.targets.isEmpty
    }

    private static func symbol(_ program: StateProgram, _ design: SavedDesign) -> String {
        let kinds = (design.spec.state ?? []).filter { program.targets.contains($0.key) }.map(\.kind)
        if program.isUndo { return "arrow.uturn.backward" }
        if kinds.contains(.timer) { return "timer" }
        if kinds.contains(.flag) { return "checkmark.circle.fill" }
        if kinds.contains(.choice) { return "list.bullet" }
        if kinds.contains(.date) { return "clock.fill" }
        return design.spec.allLayers.lazy.compactMap { layer -> String? in
            guard case .icon(let icon) = layer.content, Bindings.soleBinding(icon.symbol) == nil, !["plus", "minus"].contains(icon.symbol) else { return nil }
            return icon.symbol
        }.first ?? "plus.circle.fill"
    }

    private static func design(of action: QuickAction, in designs: [SavedDesign]) -> SavedDesign? {
        // The design may have been edited since: the button must still be there.
        designs.first { $0.id == action.designID && $0.spec.allLayouts.flatMap(\.layers).contains { layer in
            if case .button(let button) = layer.content { button.action.rawValue == "state.run" && button.arg == action.run } else { false }
        } }
    }

    /// The tap to run, with the design's variables as they are now; nil when the design or its button is gone.
    public static func tap(for action: QuickAction, in designs: [SavedDesign]) -> StateTap? {
        design(of: action, in: designs).map { StateTap(scope: $0.stateScope, variables: $0.spec.state ?? [], run: action.run) }
    }

    /// Runs it on the shared store; false when there is nothing to run.
    @discardableResult
    public static func run(_ action: QuickAction, designs: [SavedDesign], cache: DataCache = DataCache(), at date: Date = .now, zone: TimeZone = .current) throws -> Bool {
        guard let tap = tap(for: action, in: designs) else { return false }
        _ = try cache.modify(WidgetStates.cacheName, initial: WidgetStates()) { $0.run(tap, at: date, zone: zone) }
        return true
    }

    /// What the control shows; nil when the design or its button is gone.
    public static func status(of action: QuickAction, in designs: [SavedDesign], states: WidgetStates, language: String,
                              at date: Date = .now, zone: TimeZone = .current) -> QuickActionStatus? {
        guard let design = design(of: action, in: designs), let program = StateProgram(action.run) else { return nil }
        var status = QuickActionStatus(title: action.title.resolved(language: language), value: "", symbol: action.symbol, isOn: false)
        guard let variable = design.spec.state?.first(where: { program.targets.contains($0.key) && $0.formula == nil }) else { return status }
        var data = DataSnapshot()
        data.states = states
        var context = RenderContext(date: date, language: language, timeZone: zone, data: data)
        context.stateScope = design.stateScope
        let resolver = BindingResolver(spec: design.spec, context: context)
        let name = "{{state.\(variable.key)"
        switch variable.kind {
        case .flag: status.isOn = resolver.number(name + "}}") == 1
        case .number:
            status.value = resolver.render(variable.target == nil ? name + "}}" : name + "}} / " + name + ".goal}}")
            status.isOn = (resolver.number(name + ".progress}}") ?? 0) >= 1
        case .choice: status.value = resolver.render(name + ".label}}")
        case .timer:
            status.value = resolver.render(name + ".time}}")
            status.isOn = resolver.number(name + ".running}}") == 1
        case .date: break
        }
        return status
    }
}
