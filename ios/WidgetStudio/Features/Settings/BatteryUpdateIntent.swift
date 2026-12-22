import AppIntents
import WidgetKitCore

/// A Shortcuts action (ADR-042): an automation passes "Get Battery Level" here, because iOS rounds the
/// level it gives apps to 5%. The level goes to the shared container and the battery widgets reload.
struct BatteryUpdateIntent: AppIntent {
    static var title: LocalizedStringResource = "settings.battery.intent"
    static var description = IntentDescription("settings.battery.intent.about")
    static var openAppWhenRun = false

    @Parameter(title: "settings.battery.intent.level")
    var level: Double

    static var parameterSummary: some ParameterSummary {
        Summary("settings.battery.intent \(\.$level)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard await DeviceData.recordExactBattery(level) else { throw InvalidLevel() }
        await RefreshEngine.changed([.device], reason: "battery automation")
        return .result()
    }

    struct InvalidLevel: Error, CustomLocalizedStringResourceConvertible {
        var localizedStringResource: LocalizedStringResource { "settings.battery.intent.invalid" }
    }
}
