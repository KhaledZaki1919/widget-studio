import SwiftUI
import WidgetKitCore

/// Editor → Live data and refresh (ADR-068): how often the design asks for new data, the refresh button and the marks it can
/// carry, and where each of its sources stands. What iOS doesn't allow is said here in words, never offered as a choice.
struct LiveDataSection: View {
    @Bindable var model: EditorModel
    @State private var noRoom = false

    private var spec: WidgetSpec { model.design.spec }
    private var sources: [Capabilities.Named] { Capabilities.sources(of: spec) }

    var body: some View {
        if !sources.isEmpty {
            Section {
                Picker("editor.refresh.mode", selection: $model.refreshMode) {
                    ForEach(RefreshMode.allCases) { Text(Self.title($0)).tag($0) }
                }
                .accessibilityIdentifier("ax.editor.refresh.mode")
                if !spec.family.isLockScreen {
                    piece(.button, "editor.refresh.button")
                    piece(.updated, "editor.refresh.updated")
                    piece(.stale, "editor.refresh.stale")
                }
                NavigationLink { SourcesView(spec: spec) } label: { Label("editor.refresh.sources", systemImage: "dot.radiowaves.left.and.right") }
                    .accessibilityIdentifier("ax.editor.refresh.sources")
                if DataRequirements.groups(for: spec).contains(.device) {
                    NavigationLink { BatteryAccuracyView() } label: { Label("settings.battery.title", systemImage: "battery.75") }
                        .accessibilityIdentifier("ax.editor.battery")
                }
            } header: {
                Text("editor.refresh.title")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(Self.about(model.refreshMode))
                    if noRoom { Text("editor.refresh.noRoom").foregroundStyle(.orange) }
                }
            }
        }
    }

    private func piece(_ piece: RefreshPiece, _ title: LocalizedStringKey) -> some View {
        Toggle(title, isOn: Binding(get: { piece.isOn(spec) }, set: { noRoom = !model.set(piece, on: $0) }))
            .accessibilityIdentifier("ax.editor.refresh.\(piece.rawValue)")
    }

    static func title(_ mode: RefreshMode) -> LocalizedStringKey {
        switch mode {
        case .smart: "editor.refresh.smart"
        case .saver: "editor.refresh.saver"
        case .manual: "editor.refresh.manual"
        }
    }

    static func about(_ mode: RefreshMode) -> LocalizedStringKey {
        switch mode {
        case .smart: "editor.refresh.smart.about"
        case .saver: "editor.refresh.saver.about"
        case .manual: "editor.refresh.manual.about"
        }
    }
}

/// Each source of a design: what brings a new value, when this one was read, and the permission it needs.
struct SourcesView: View {
    @Environment(LiveDataModel.self) private var live
    let spec: WidgetSpec

    var body: some View {
        List {
            Section {
                ForEach(Capabilities.sources(of: spec)) { source in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: source.title.resolved(language: RenderContext.preferredLanguage)).font(.headline)
                        if let policy = SourcePolicy.of(source.id) {
                            Text(Self.how(policy)).font(.footnote).foregroundStyle(.secondary)
                        }
                        if let measured = live.measured(source.id) {
                            Text("editor.refresh.read \(measured.formatted(date: .omitted, time: .shortened))").font(.footnote)
                        }
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                }
            } footer: {
                Text("editor.refresh.limits")
            }
            let permissions = Capabilities.permissions(for: spec, on: .ios)
            if !permissions.isEmpty {
                Section("editor.refresh.permissions") {
                    ForEach(permissions) { Text(verbatim: $0.title.resolved(language: RenderContext.preferredLanguage)) }
                }
            }
        }
        .navigationTitle("editor.refresh.sources")
        .task { await live.refresh() }
        .refreshable { await live.refresh() }
    }

    static func how(_ policy: SourcePolicy) -> LocalizedStringKey {
        switch policy.strategy {
        case .system: "editor.refresh.how.system"
        case .calculated: "editor.refresh.how.calculated"
        case .event: "editor.refresh.how.event"
        case .poll: "editor.refresh.how.poll"
        case .network: "editor.refresh.how.network"
        case .user: "editor.refresh.how.user"
        case .static: "editor.refresh.how.static"
        }
    }
}
