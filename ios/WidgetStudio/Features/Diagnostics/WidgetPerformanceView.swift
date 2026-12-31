import SwiftUI
import WidgetKitCore

/// Settings → Diagnostics → Widget diagnostics and performance (ADR-068): how long the last taps took, what the widgets read,
/// and which reloads happened. iOS tells no app when a new picture reaches the screen, so the screen says what is measured
/// and what isn't.
struct WidgetPerformanceView: View {
    @Environment(DesignsModel.self) private var designs
    @State private var report: PerformanceReport?

    var body: some View {
        List {
            if let report {
                summary(report)
                taps(report)
                widgets(report)
                timelines(report)
                Section {
                    ShareLink(item: report.text(version: AppInfo.versionText, system: "iOS \(UIDevice.current.systemVersion)")) {
                        Label("diag.share", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("ax.diag.performance.share")
                } footer: {
                    Text("diag.performance.privacy")
                }
            }
        }
        .accessibilityIdentifier("ax.diag.performance")
        .navigationTitle("diag.performance.title")
        .onAppear(perform: load)
        .refreshable { load() }
    }

    private func load() {
        report = PerformanceReport(shared: designs.isShared, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    private func summary(_ report: PerformanceReport) -> some View {
        Section {
            part("diag.performance.saved", report.taps.summary(\.saved))
            part("diag.performance.returned", report.taps.summary(\.returned))
            part("diag.performance.ready", report.taps.summary(\.answered))
            LabeledContent("diag.performance.failed") { Text(verbatim: "\(report.count(.failed) + report.count(.refused))") }
            LabeledContent("diag.group.shared") { Text(verbatim: report.shared ? "✓" : "✗") }
        } header: {
            Text("diag.performance.summary")
        } footer: {
            Text(report.shared ? "diag.performance.footer" : "diag.performance.notShared")
        }
    }

    private func part(_ title: LocalizedStringKey, _ sum: (median: Double, worst: Double, count: Int)?) -> some View {
        LabeledContent(title) {
            Text(verbatim: sum.map { "\(PerformanceReport.milliseconds($0.median)) · max \(PerformanceReport.milliseconds($0.worst))" } ?? "—")
                .monospacedDigit()
        }
    }

    private func taps(_ report: PerformanceReport) -> some View {
        Section("diag.performance.taps") {
            if report.taps.taps.isEmpty { Text("diag.performance.noTaps").foregroundStyle(.secondary) }
            ForEach(Array(report.taps.taps.reversed().prefix(15).enumerated()), id: \.offset) { _, tap in
                row(tap.action + " · " + tap.outcome.rawValue,
                    [tap.at.formatted(date: .omitted, time: .standard), tap.kind, "saved " + PerformanceReport.milliseconds(tap.saved),
                     "ready " + PerformanceReport.milliseconds(tap.answered), tap.revision.map { "rev \($0)" }])
            }
        }
    }

    private func widgets(_ report: PerformanceReport) -> some View {
        Section("diag.performance.widgets") {
            if report.index.isEmpty { Text("diag.reloads.none").foregroundStyle(.secondary) }
            ForEach(report.index.keys.sorted(), id: \.self) { kind in
                let shown = report.index[kind] ?? []
                row(kind, [Set(shown.flatMap(\.sources)).sorted().joined(separator: ", "),
                           shown.map(\.seen).max()?.formatted(date: .omitted, time: .shortened)])
            }
        }
    }

    private func timelines(_ report: PerformanceReport) -> some View {
        Section("diag.section.reloads") {
            ForEach(Array(report.reloads.suffix(20).reversed().enumerated()), id: \.offset) { _, entry in
                row(entry.kind, [entry.date.formatted(date: .omitted, time: .standard), entry.reason, entry.entries.map { "\($0) entries" },
                                 entry.next.map { "next " + $0.formatted(date: .omitted, time: .shortened) }])
            }
        }
    }

    /// Technical names stay in English and left to right.
    private func row(_ title: String, _ details: [String?]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title).font(.footnote.monospaced())
            Text(verbatim: details.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}
