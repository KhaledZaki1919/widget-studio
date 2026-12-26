import SwiftUI
import WidgetKitCore

/// Settings → Battery accuracy (ADR-042): what the widget shows, why iOS rounds it, and the Shortcuts
/// automation that sends the exact level.
struct BatteryAccuracyView: View {
    @Environment(LiveDataModel.self) private var live
    @Environment(DesignsModel.self) private var designs
    @Environment(\.openURL) private var openURL
    @State private var exact: BatteryReading?

    var body: some View {
        List {
            Section {
                LabeledContent("settings.battery.now") { Text(verbatim: percent(live.inputs.device.battery)) }
                    .accessibilityIdentifier("ax.settings.battery.now")
                if let measured = live.inputs.device.battery?.levelMeasured {
                    LabeledContent("settings.battery.updated") { Text(measured, style: .relative) }
                }
                LabeledContent("settings.battery.exact") {
                    if let exact {
                        VStack(alignment: .trailing) {
                            Text(verbatim: percent(exact))
                            Text(exact.measured, style: .relative).font(.caption)
                        }
                    } else {
                        Text("settings.battery.never")
                    }
                }
            } footer: {
                Text("settings.battery.why")
            }
            if !designs.isShared {
                Section {
                    Label("settings.battery.shared.off", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                }
            }
            Section("settings.battery.steps") {
                ForEach(1...5, id: \.self) { step in
                    Label {
                        Text(LocalizedStringKey(key: "settings.battery.step\(step)"))
                    } icon: {
                        Text(verbatim: "\(step)")
                            .font(.caption.weight(.bold))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.accentColor.opacity(0.2)))
                    }
                }
                Button("settings.battery.open") {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                }
                .accessibilityIdentifier("ax.settings.battery.open")
            }
        }
        .navigationTitle("settings.battery.title")
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func reload() async {
        exact = DataCache().read(BatteryReading.self, BatteryReading.exactCacheName)
        live.deviceEvent(.device)
    }

    private func percent(_ reading: BatteryReading?) -> String {
        reading.map { "\(Int(($0.level * 100).rounded()))%" } ?? "—"
    }
}
