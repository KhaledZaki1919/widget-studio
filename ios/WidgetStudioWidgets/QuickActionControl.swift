import AppIntents
import SwiftUI
import WidgetKit
import WidgetKitCore

/// Runs the button chosen in Settings → Control Center (ADR-063): the design's own command on the shared store.
struct QuickActionIntent: AppIntent {
    static var title: LocalizedStringResource = "widget.control.action"
    static var description = IntentDescription("widget.control.action.about")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        guard let action = QuickActions.load(), try QuickActions.run(action, designs: SharedStore().designs()) else { return .result() }
        WidgetLog.add("control \(action.run)")
        await RefreshEngine.changed([.app], reason: "control")
        return .result()
    }
}

/// The control for Control Center, the Lock Screen's corners and the Action Button (iOS 18). Static, like every widget here
/// (ADR-013): what it does is chosen in the app, not by editing the control.
@available(iOS 18.0, *)
struct QuickActionControl: ControlWidget {
    // The iOS 27 SDK puts ControlWidget on the main actor; intents name this kind from anywhere.
    nonisolated static let kind = "com.khaled.widgetstudio.control.quick"

    struct Provider: ControlValueProvider {
        var previewValue: QuickActionStatus {
            QuickActionStatus(title: String(localized: "widget.control.action"), value: "3 / 8", symbol: "plus.circle.fill", isOn: false)
        }

        func currentValue() async throws -> QuickActionStatus {
            let empty = QuickActionStatus(title: String(localized: "widget.control.empty"), value: "", symbol: "hand.tap", isOn: false)
            guard let action = QuickActions.load() else { return empty }
            return QuickActions.status(of: action, in: SharedStore().designs(), states: WidgetStates.load(), language: RenderContext.preferredLanguage) ?? empty
        }
    }

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind, provider: Provider()) { status in
            ControlWidgetButton(action: QuickActionIntent()) {
                Label {
                    Text(verbatim: status.title)
                    if !status.value.isEmpty { Text(verbatim: status.value) }
                } icon: {
                    Image(systemName: status.symbol)
                }
            }
            .tint(status.isOn ? .green : .accentColor)
        }
        .displayName("widget.control.action")
        .description("widget.control.action.about")
    }
}
