import AppIntents
import WidgetKitCore

/// A Shortcuts action (ADR-042, ADR-068). An automation can pass "Get Battery Level" here, because iOS rounds the level it gives
/// apps to 5%, or run it alone when the charger is connected or Low Power Mode changes: nothing else tells a sleeping widget.
/// It reads the battery again, keeps the exact level when it fits, and reloads the widgets that show either. The app stays closed.
struct BatteryUpdateIntent: AppIntent {
    static var title: LocalizedStringResource = "settings.battery.intent"
    static var description = IntentDescription("settings.battery.intent.about")
    static var openAppWhenRun = false

    @Parameter(title: "settings.battery.intent.level")
    var level: Double?

    static var parameterSummary: some ParameterSummary {
        Summary("settings.battery.intent \(\.$level)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let start = Date.now
        var received: BatteryReading.Received?
        if let level { received = await DeviceData.recordExactBattery(level) }
        // The reading of this moment goes to the shared container whatever became of the level.
        let device = await DeviceData.read(groups: [.device], language: RenderContext.preferredLanguage)
        AutomationReport(at: start, level: level, result: received, native: device.battery).save()
        await RefreshEngine.changed([.device, .system], reason: "battery automation")
        switch received {
        case .invalid: throw InvalidLevel()
        case .mismatch: throw WrongLevel()
        default: return .result()
        }
    }

    struct InvalidLevel: Error, CustomLocalizedStringResourceConvertible {
        var localizedStringResource: LocalizedStringResource { "settings.battery.intent.invalid" }
    }

    struct WrongLevel: Error, CustomLocalizedStringResourceConvertible {
        var localizedStringResource: LocalizedStringResource { "settings.battery.intent.mismatch" }
    }
}
