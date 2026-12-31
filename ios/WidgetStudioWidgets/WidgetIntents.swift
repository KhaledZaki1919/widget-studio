import AppIntents
import SwiftUI
import WidgetKit
import WidgetKitCore

// Interactive widget buttons (iOS 17, ADR-016): tasbeeh +1 / next dhikr / reset and stopwatch
// start/stop. They run in the widget extension and keep their state in its own container, so
// they need no App Group. Each run is logged; the large check widget shows whether they ran on
// this install (ADR-013 showed AppIntent configuration doesn't render on Fast Store).

struct CounterIncrementIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.counter.increment"
    static var isDiscoverable = false

    /// The template's `target` field (the button's arg), for auto-advance; 0 = none.
    @Parameter(title: "widget.intent.counter.target", default: 0)
    var target: Int

    init() {}

    init(target: Int) {
        self.target = target
    }

    func perform() async throws -> some IntentResult {
        let settings = AppSettings.load()
        let counter = try DataCache().modify(CounterState.cacheName, initial: CounterState()) { state in
            state.increment(list: settings.dhikrList, target: target, autoAdvance: settings.tasbeehAutoAdvance)
        }
        WidgetLog.add("intent counter +1 -> \(counter.count(in: settings.dhikrList)) (dhikr \(counter.index + 1))")
        await RefreshEngine.changed([.app], reason: String(describing: Self.self))
        return .result()
    }
}

/// Resets the current dhikr only.
struct CounterResetIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.counter.reset"
    static var isDiscoverable = false

    func perform() async throws -> some IntentResult {
        try DataCache().modify(CounterState.cacheName, initial: CounterState()) { state in
            state.reset(list: AppSettings.load().dhikrList)
        }
        WidgetLog.add("intent counter reset")
        await RefreshEngine.changed([.app], reason: String(describing: Self.self))
        return .result()
    }
}

/// The next dhikr in the list (each keeps its own count).
struct CounterNextIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.counter.next"
    static var isDiscoverable = false

    func perform() async throws -> some IntentResult {
        let counter = try DataCache().modify(CounterState.cacheName, initial: CounterState()) { state in
            state.next(list: AppSettings.load().dhikrList)
        }
        WidgetLog.add("intent counter next -> dhikr \(counter.index + 1)")
        await RefreshEngine.changed([.app], reason: String(describing: Self.self))
        return .result()
    }
}

struct StopwatchToggleIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.stopwatch.toggle"
    static var isDiscoverable = false

    func perform() async throws -> some IntentResult {
        let stopwatch = try DataCache().modify(StopwatchState.cacheName, initial: StopwatchState()) { state in
            state.toggle()
        }
        WidgetLog.add("intent stopwatch \(stopwatch.isRunning ? "started" : "stopped")")
        await RefreshEngine.changed([.app], reason: String(describing: Self.self))
        return .result()
    }
}

/// Starts, pauses or resumes the timer; `minutes` sets its length when it starts (ADR-027).
struct TimerToggleIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.timer.toggle"
    static var isDiscoverable = false

    @Parameter(title: "widget.intent.timer.minutes", default: 0)
    var minutes: Int

    init() {}

    init(minutes: Int) {
        self.minutes = minutes
    }

    func perform() async throws -> some IntentResult {
        try DataCache().modify(TimerState.cacheName, initial: TimerState()) { state in
            state.toggle(minutes: minutes > 0 ? minutes : nil)
        }
        WidgetLog.add("intent timer toggle")
        await RefreshEngine.changed([.app], reason: String(describing: Self.self))
        return .result()
    }
}

struct TimerAddIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.timer.add"
    static var isDiscoverable = false

    @Parameter(title: "widget.intent.timer.minutes", default: 5)
    var minutes: Int

    init() {}

    init(minutes: Int) {
        self.minutes = minutes
    }

    func perform() async throws -> some IntentResult {
        try DataCache().modify(TimerState.cacheName, initial: TimerState()) { state in
            state.add(minutes: minutes)
        }
        WidgetLog.add("intent timer add \(minutes)")
        await RefreshEngine.changed([.app], reason: String(describing: Self.self))
        return .result()
    }
}

struct TimerResetIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.intent.timer.reset"
    static var isDiscoverable = false

    func perform() async throws -> some IntentResult {
        try DataCache().modify(TimerState.cacheName, initial: TimerState()) { state in
            state.reset()
        }
        WidgetLog.add("intent timer reset")
        await RefreshEngine.changed([.app], reason: String(describing: Self.self))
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

    init() {}

    init(command: String) {
        self.command = command
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard RemoteControls.current().isOn(.music) else { return .result() }
        let done = await MediaControl.send(command)
        WidgetLog.add("intent \(command) \(done ? "sent" : "not allowed")")
        if done {
            await RefreshEngine.changed([.media], reason: command)
        }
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

    init() {}

    init(id: String) {
        self.id = id
    }

    func perform() async throws -> some IntentResult {
        guard !id.isEmpty else { return .result() }
        do {
            try TaskStore().toggle(id: id)
            WidgetLog.add("intent task toggled")
            await RefreshEngine.changed([.tasks, .reminders], reason: "task toggle")
        } catch {
            WidgetLog.add("intent task failed: \(error)")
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

    init() {}

    init(payload: String) {
        self.payload = payload
    }

    func perform() async throws -> some IntentResult {
        guard let tap = StateTap(payload: payload) else { return .result() }
        try DataCache().modify(WidgetStates.cacheName, initial: WidgetStates()) { $0.run(tap) }
        WidgetLog.add("intent state \(tap.run)")
        // The control shows the same number (ADR-063).
        if #available(iOS 18.0, *) { ControlCenter.shared.reloadControls(ofKind: QuickActionControl.kind) }
        await RefreshEngine.changed([.app], reason: String(describing: Self.self))
        return .result()
    }
}

/// Interactive controls for the renderer's button layers (`specActionButton`). Everything else
/// keeps the default link to the app, which follows the catalog (Shortcut, hint, open…).
enum WidgetActionButtons {
    static let make: SpecActionButton = { action, arg in
        switch action.rawValue {
        case "counter.increment": AnyView(button(CounterIncrementIntent(target: arg.flatMap { Int($0) } ?? 0)))
        case "counter.reset": AnyView(button(CounterResetIntent()))
        case "counter.next": AnyView(button(CounterNextIntent()))
        case "stopwatch.toggle": AnyView(button(StopwatchToggleIntent()))
        case "task.toggle": (arg ?? "").isEmpty ? nil : AnyView(button(TaskToggleIntent(id: arg ?? "")))
        case "state.run": arg.map { AnyView(button(StateRunIntent(payload: $0))) }
        case "timer.toggle": AnyView(button(TimerToggleIntent(minutes: arg.flatMap { Int($0) } ?? 0)))
        case "timer.add": AnyView(button(TimerAddIntent(minutes: arg.flatMap { Int($0) } ?? 5)))
        case "timer.reset": AnyView(button(TimerResetIntent()))
        // Old transport buttons sometimes carry arg "shortcut". Explicit shortcut.run stays separate.
        case "media.playPause", "media.next", "media.previous":
            MediaControl.isAuthorized ? AnyView(button(MediaControlIntent(command: action.rawValue))) : nil
        default: nil
        }
    }

    static func button<Intent: AppIntent>(_ intent: Intent) -> some View {
        Button(intent: intent) {
            Color.clear.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
