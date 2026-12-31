import AppIntents
import SwiftUI
import WidgetKit
import WidgetKitCore

// Interactive widget buttons (iOS 17, ADR-016): tasbeeh +1 / next dhikr / reset and stopwatch
// start/stop. They run in the widget extension and keep their state in its own container, so
// they need no App Group. Each run is logged; the large check widget shows whether they ran on
// this install (ADR-013 showed AppIntent configuration doesn't render on Fast Store).

/// What every local tap does, and nothing more (ADR-068): change the value on disk, note how it went, and hand back to iOS,
/// which then rebuilds the tapped widget. No design, download, purchase check or list of widgets is touched on the way.
enum TapRunner {
    /// `change` saves before it returns: the timeline that follows reads what it wrote. `scope`: whose variables it changes,
    /// nil for the counter, the stopwatch and the timer that every widget shares.
    static func run(_ action: String, kind: String, scope: String? = nil, groups: Set<Bindings.Group> = [.app],
                    change: () throws -> (revision: Int?, changed: Bool)) throws {
        let start = Date.now
        func passed() -> Double { Date.now.timeIntervalSince(start) * 1000 }
        let kind = kind.isEmpty ? nil : kind
        var tap = TapTrace.Tap(action: action, kind: kind, at: start, outcome: .failed)
        do {
            let result = try change()
            tap.saved = passed()
            tap.revision = result.revision
            tap.outcome = result.changed ? .changed : .unchanged
            // Other widgets with the same value; the control only when one was chosen.
            RefreshEngine.tapped(kind, scope: scope, groups: groups)
            if #available(iOS 18.0, *), scope != nil, QuickActions.load() != nil { ControlCenter.shared.reloadControls(ofKind: QuickActionControl.kind) }
        } catch {
            TapTrace.record(tap)
            throw error
        }
        tap.returned = passed()
        TapTrace.record(tap)
        WidgetLog.add("tap \(action) \(tap.outcome.rawValue) \(Int(tap.returned ?? 0))ms")
    }

    /// A button whose own data can't be read: written down, so it isn't silent.
    static func refuse(_ action: String, kind: String) {
        TapTrace.record(.init(action: action, kind: kind.isEmpty ? nil : kind, at: .now, outcome: .refused))
    }

    /// One change of a small state everyone shares.
    static func modify<State: Codable & Equatable>(_ name: String, _ initial: State, _ change: @escaping (inout State) -> Void) throws -> (revision: Int?, changed: Bool) {
        var before = initial
        let after = try DataCache().modify(name, initial: initial) { state in
            before = state
            change(&state)
        }
        return (nil, after != before)
    }
}

struct CounterIncrementIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.counter.increment"
    static var isDiscoverable = false

    /// The template's `target` field (the button's arg), for auto-advance; 0 = none.
    @Parameter(title: "widget.intent.counter.target", default: 0)
    var target: Int
    /// The widget it is in.
    @Parameter(title: "widget.intent.kind", default: "")
    var kind: String

    init() {}

    init(target: Int, kind: String) {
        self.target = target
        self.kind = kind
    }

    func perform() async throws -> some IntentResult {
        let settings = AppSettings.load(), target = target
        try TapRunner.run("counter.increment", kind: kind) {
            try TapRunner.modify(CounterState.cacheName, CounterState()) {
                $0.increment(list: settings.dhikrList, target: target, autoAdvance: settings.tasbeehAutoAdvance)
            }
        }
        return .result()
    }
}

/// Resets the current dhikr only.
struct CounterResetIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.counter.reset"
    static var isDiscoverable = false

    @Parameter(title: "widget.intent.kind", default: "")
    var kind: String

    init() {}

    init(kind: String) {
        self.kind = kind
    }

    func perform() async throws -> some IntentResult {
        let list = AppSettings.load().dhikrList
        try TapRunner.run("counter.reset", kind: kind) { try TapRunner.modify(CounterState.cacheName, CounterState()) { $0.reset(list: list) } }
        return .result()
    }
}

/// The next dhikr in the list (each keeps its own count).
struct CounterNextIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.counter.next"
    static var isDiscoverable = false

    @Parameter(title: "widget.intent.kind", default: "")
    var kind: String

    init() {}

    init(kind: String) {
        self.kind = kind
    }

    func perform() async throws -> some IntentResult {
        let list = AppSettings.load().dhikrList
        try TapRunner.run("counter.next", kind: kind) { try TapRunner.modify(CounterState.cacheName, CounterState()) { $0.next(list: list) } }
        return .result()
    }
}

struct StopwatchToggleIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.stopwatch.toggle"
    static var isDiscoverable = false

    @Parameter(title: "widget.intent.kind", default: "")
    var kind: String

    init() {}

    init(kind: String) {
        self.kind = kind
    }

    func perform() async throws -> some IntentResult {
        try TapRunner.run("stopwatch.toggle", kind: kind) { try TapRunner.modify(StopwatchState.cacheName, StopwatchState()) { $0.toggle() } }
        return .result()
    }
}

/// Starts, pauses or resumes the timer; `minutes` sets its length when it starts (ADR-027).
struct TimerToggleIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.timer.toggle"
    static var isDiscoverable = false

    @Parameter(title: "widget.intent.timer.minutes", default: 0)
    var minutes: Int
    @Parameter(title: "widget.intent.kind", default: "")
    var kind: String

    init() {}

    init(minutes: Int, kind: String) {
        self.minutes = minutes
        self.kind = kind
    }

    func perform() async throws -> some IntentResult {
        let minutes = minutes
        try TapRunner.run("timer.toggle", kind: kind) {
            try TapRunner.modify(TimerState.cacheName, TimerState()) { $0.toggle(minutes: minutes > 0 ? minutes : nil) }
        }
        return .result()
    }
}

struct TimerAddIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.timer.add"
    static var isDiscoverable = false

    @Parameter(title: "widget.intent.timer.minutes", default: 5)
    var minutes: Int
    @Parameter(title: "widget.intent.kind", default: "")
    var kind: String

    init() {}

    init(minutes: Int, kind: String) {
        self.minutes = minutes
        self.kind = kind
    }

    func perform() async throws -> some IntentResult {
        let minutes = minutes
        try TapRunner.run("timer.add", kind: kind) { try TapRunner.modify(TimerState.cacheName, TimerState()) { $0.add(minutes: minutes) } }
        return .result()
    }
}

struct TimerResetIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.timer.reset"
    static var isDiscoverable = false

    @Parameter(title: "widget.intent.kind", default: "")
    var kind: String

    init() {}

    init(kind: String) {
        self.kind = kind
    }

    func perform() async throws -> some IntentResult {
        try TapRunner.run("timer.reset", kind: kind) { try TapRunner.modify(TimerState.cacheName, TimerState()) { $0.reset() } }
        return .result()
    }
}

/// Apple Music controls, run in the extension (ADR-027). Whether they run on the Fast Store
/// install shows in the step log and in Diagnostics → Media.
struct MediaControlIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.media"
    static var isDiscoverable = false

    /// `media.playPause`, `media.next` or `media.previous`.
    @Parameter(title: "widget.intent.media.command")
    var command: String
    @Parameter(title: "widget.intent.kind", default: "")
    var kind: String

    init() {}

    init(command: String, kind: String) {
        self.command = command
        self.kind = kind
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard RemoteControls.current().isOn(.music) else {
            TapRunner.refuse(command, kind: kind)
            return .result()
        }
        let start = Date.now
        // Returns as soon as the player shows the change, at most a third of a second later: the timeline reads the player.
        let done = await MediaControl.send(command)
        let passed = Date.now.timeIntervalSince(start) * 1000
        if done { RefreshEngine.tapped(kind, scope: nil, groups: [.media]) }
        TapTrace.record(.init(action: command, kind: kind, at: start, saved: done ? passed : nil, returned: passed, outcome: done ? .changed : .refused))
        return .result()
    }
}

/// Ticks a task in the widget itself (ADR-028): Reminders is shared with the app without an App
/// Group, and WidgetKit redraws after an intent runs.
struct TaskToggleIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.task.toggle"
    static var isDiscoverable = false

    @Parameter(title: "widget.intent.task.id", default: "")
    var id: String
    @Parameter(title: "widget.intent.kind", default: "")
    var kind: String

    init() {}

    init(id: String, kind: String) {
        self.id = id
        self.kind = kind
    }

    func perform() async throws -> some IntentResult {
        guard !id.isEmpty else {
            TapRunner.refuse("task.toggle", kind: kind)
            return .result()
        }
        // A task that is gone is no reason for an error message on the home screen; the trace keeps it.
        try? TapRunner.run("task.toggle", kind: kind, groups: [.tasks, .reminders]) {
            try TaskStore().toggle(id: id)
            return (nil, true)
        }
        return .result()
    }
}

/// Changes the widget's own variables (ADR-058). The payload carries the design's id, its variables and the commands.
struct StateRunIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.state.run"
    static var isDiscoverable = false

    @Parameter(title: "widget.intent.state.payload", default: "")
    var payload: String
    @Parameter(title: "widget.intent.kind", default: "")
    var kind: String

    init() {}

    init(payload: String, kind: String) {
        self.payload = payload
        self.kind = kind
    }

    func perform() async throws -> some IntentResult {
        guard let tap = StateTap(payload: payload) else {
            TapRunner.refuse("state.run", kind: kind)
            return .result()
        }
        try TapRunner.run("state.run", kind: kind, scope: tap.scope) {
            let result = try StateStore().run(tap)
            return (result.revision, result.changed)
        }
        return .result()
    }
}

/// Reads the widget's sources again without opening the app (ADR-068): the phone's own values, and what is downloaded, within
/// the time iOS gives. What came of it is written down for `data.status`; the timeline that follows shows what is stored.
struct WidgetRefreshIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.refresh"
    static var isDiscoverable = false

    @Parameter(title: "widget.intent.state.payload", default: "")
    var payload: String
    @Parameter(title: "widget.intent.kind", default: "")
    var kind: String

    init() {}

    init(payload: String, kind: String) {
        self.payload = payload
        self.kind = kind
    }

    func perform() async throws -> some IntentResult {
        guard let request = RefreshRequest(payload: payload) else {
            TapRunner.refuse("widget.refresh", kind: kind)
            return .result()
        }
        let start = Date.now
        let inputs = await WidgetData.inputs(for: WidgetData.Wanted(request), pace: .asked, now: start)
        let outcome = inputs.measured.problem ?? .updated
        if !kind.isEmpty { RefreshReport.record(outcome, kind: kind) }
        RefreshEngine.tapped(kind, scope: nil, groups: request.groups.subtracting([.time, .app, .field, .refresh]))
        let passed = Date.now.timeIntervalSince(start) * 1000
        TapTrace.record(.init(action: "widget.refresh", kind: kind, at: .now, saved: passed, returned: passed, outcome: outcome == .updated ? .changed : .failed))
        return .result()
    }
}

/// Interactive controls for the renderer's button layers (`specActionButton`). Everything else
/// keeps the default link to the app, which follows the catalog (Shortcut, hint, open…).
enum WidgetActionButtons {
    /// `kind`: the widget the buttons are in. iOS rebuilds that one by itself after a tap.
    static func make(_ kind: String) -> SpecActionButton {
        { action, arg in
            switch action.rawValue {
            case "counter.increment": AnyView(button(CounterIncrementIntent(target: arg.flatMap { Int($0) } ?? 0, kind: kind)))
            case "counter.reset": AnyView(button(CounterResetIntent(kind: kind)))
            case "counter.next": AnyView(button(CounterNextIntent(kind: kind)))
            case "stopwatch.toggle": AnyView(button(StopwatchToggleIntent(kind: kind)))
            case "task.toggle": (arg ?? "").isEmpty ? nil : AnyView(button(TaskToggleIntent(id: arg ?? "", kind: kind)))
            case "state.run": arg.map { AnyView(button(StateRunIntent(payload: $0, kind: kind))) }
            case "widget.refresh": arg.map { AnyView(button(WidgetRefreshIntent(payload: $0, kind: kind))) }
            case "timer.toggle": AnyView(button(TimerToggleIntent(minutes: arg.flatMap { Int($0) } ?? 0, kind: kind)))
            case "timer.add": AnyView(button(TimerAddIntent(minutes: arg.flatMap { Int($0) } ?? 5, kind: kind)))
            case "timer.reset": AnyView(button(TimerResetIntent(kind: kind)))
            // Old transport buttons sometimes carry arg "shortcut". Explicit shortcut.run stays separate.
            case "media.playPause", "media.next", "media.previous":
                MediaControl.isAuthorized ? AnyView(button(MediaControlIntent(command: action.rawValue, kind: kind))) : nil
            default: nil
            }
        }
    }

    static func button<Intent: AppIntent>(_ intent: Intent) -> some View {
        Button(intent: intent) {
            Color.clear.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
