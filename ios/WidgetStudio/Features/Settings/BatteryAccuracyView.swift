import SwiftUI
import WidgetKitCore

/// Settings → Battery accuracy (ADR-042, ADR-068): what the widget shows and where the number comes from, why iOS rounds it, the
/// automations that bring the exact level and the charger to the widget at once, and what the last automation really sent.
struct BatteryAccuracyView: View {
    @Environment(LiveDataModel.self) private var live
    @Environment(DesignsModel.self) private var designs
    @Environment(\.openURL) private var openURL
    @State private var report: AutomationReport?

    private var reading: BatteryReading? { live.inputs.device.battery }

    var body: some View {
        List {
            nowSection
            reportSection
            if !designs.isShared {
                Section {
                    Label("settings.battery.shared.off", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                }
            }
            steps("settings.battery.power", count: 4, footer: "settings.battery.power.footer") { "settings.battery.power.step\($0)" }
            steps("settings.battery.steps", count: 5, footer: "settings.battery.test") { "settings.battery.step\($0)" }
            Section {
                Button("settings.battery.open") {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                }
                .accessibilityIdentifier("ax.settings.battery.open")
            } footer: {
                Text("settings.battery.cannotInstall")
            }
        }
        .navigationTitle("settings.battery.title")
        .task { await reload() }
        .refreshable { await reload() }
    }

    private var nowSection: some View {
        Section {
            LabeledContent("settings.battery.now") { Text(verbatim: percent(reading?.level)) }
                .accessibilityIdentifier("ax.settings.battery.now")
            LabeledContent("settings.battery.state") { Text(Self.title(reading?.state)) }
                .accessibilityIdentifier("ax.settings.battery.state")
            LabeledContent("settings.battery.source") { Text(reading?.exact == true ? "settings.battery.source.exact" : live.inputs.device.batteryCached ? "settings.battery.source.cached" : "settings.battery.source.native") }
            if let measured = reading?.levelMeasured {
                LabeledContent("settings.battery.updated") { Text(measured, style: .relative) }
            }
        } footer: {
            Text("settings.battery.why")
        }
    }

    private var reportSection: some View {
        Section("settings.battery.automation") {
            if let report {
                LabeledContent("settings.battery.automation.last") { Text(report.at, style: .relative) }
                if let level = report.level {
                    LabeledContent("settings.battery.automation.sent") { Text(verbatim: "\(level.formatted(.number.precision(.fractionLength(0...2))))") }
                }
                LabeledContent("settings.battery.automation.native") { Text(verbatim: percent(report.native?.level)) }
                LabeledContent("settings.battery.automation.charger") { Text(Self.title(report.native?.state)) }
                LabeledContent("settings.battery.automation.result") { Text(Self.title(report.result)) }
                LabeledContent("settings.battery.automation.runs") { Text(verbatim: "\(report.runs)") }
            } else {
                Text("settings.battery.automation.none").foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("ax.settings.battery.automation")
    }

    private func steps(_ title: LocalizedStringKey, count: Int, footer: LocalizedStringKey, key: @escaping (Int) -> String) -> some View {
        Section {
            ForEach(1...count, id: \.self) { step in
                Label {
                    Text(LocalizedStringKey(key: key(step)))
                } icon: {
                    Text(verbatim: "\(step)")
                        .font(.caption.weight(.bold))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.accentColor.opacity(0.2)))
                }
            }
        } header: {
            Text(title)
        } footer: {
            Text(footer)
        }
    }

    private func reload() async {
        report = AutomationReport.last()
        live.deviceEvent(.device)
    }

    private func percent(_ level: Double?) -> String {
        level.map { "\(Int(($0 * 100).rounded()))%" } ?? "—"
    }

    static func title(_ state: BatteryReading.State?) -> LocalizedStringKey {
        switch state {
        case .charging: "settings.battery.state.charging"
        case .full: "settings.battery.state.full"
        case .unplugged: "settings.battery.state.unplugged"
        case .notCharging: "settings.battery.state.notCharging"
        case nil: "settings.battery.state.unknown"
        }
    }

    static func title(_ result: BatteryReading.Received?) -> LocalizedStringKey {
        switch result {
        case .saved: "settings.battery.result.saved"
        case .invalid: "settings.battery.result.invalid"
        case .mismatch: "settings.battery.result.mismatch"
        case .notSaved: "settings.battery.result.notSaved"
        case nil: "settings.battery.result.noLevel"
        }
    }
}
