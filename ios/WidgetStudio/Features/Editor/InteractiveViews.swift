import EventKit
import MediaPlayer
import SwiftUI
import WidgetKitCore

/// The result screen's "Interactive" summary (ADR-027): what is live, what a tap does, and what only
/// looks like a control. Each item has Change, which opens that layer in the layer editor.
struct InteractiveSection: View {
    @Bindable var model: EditorModel
    private let language = RenderContext.preferredLanguage

    var body: some View {
        let summary = InteractiveSummary.build(model.design.spec, language: language)
        Section {
            if summary.isEmpty {
                Text("interactive.empty").font(.footnote).foregroundStyle(.secondary)
            }
            group("interactive.live", symbol: "waveform.path.ecg", items: summary.live)
            group("interactive.tap", symbol: "hand.tap.fill", items: summary.tappable)
            group("interactive.decorative", symbol: "paintbrush", items: summary.decorative)
        } header: {
            Text("interactive.title")
        } footer: {
            Text("interactive.footer")
        }
        .accessibilityIdentifier("ax.editor.interactive")
    }

    @ViewBuilder private func group(_ title: LocalizedStringKey, symbol: String, items: [InteractiveSummary.Item]) -> some View {
        if !items.isEmpty {
            Label(title, systemImage: symbol).font(.subheadline.weight(.semibold))
            ForEach(items) { item in row(item) }
        }
    }

    @ViewBuilder private func row(_ item: InteractiveSummary.Item) -> some View {
        let label = VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: item.title)
            if let detail = item.detail {
                Text(verbatim: detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        if item.path.isEmpty {
            label
        } else {
            NavigationLink {
                LayerDetailView(model: model, path: item.path)
            } label: {
                LabeledContent {
                    Text("interactive.change").font(.caption)
                } label: {
                    label
                }
            }
            .accessibilityIdentifier("ax.editor.interactive.change")
        }
    }
}

/// Picks a catalog capability, by group, with search. The lists come from the catalog, so a new
/// capability shows up here by itself.
struct CapabilityPicker: View {
    /// The widget's own variables (ADR-062): what each can show, or what a tap can do to it.
    struct Own: Identifiable {
        struct Item: Identifiable {
            /// A binding (`state.cups.goal`) or a command (`cups += 1`).
            let id: String
            let title: String
        }
        let id: String
        let title: String
        let items: [Item]
    }

    @Environment(\.dismiss) private var dismiss
    let capabilities: [Capability]
    var own: [Own] = []
    let selected: String?
    var onPickOwn: (String) -> Void = { _ in }
    let onPick: (Capability?) -> Void
    @State private var query = ""
    private let language = RenderContext.preferredLanguage

    private var shown: [Capability] {
        let text = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty else { return capabilities }
        return capabilities.filter { capability in
            capability.id.lowercased().contains(text) || capability.title.resolved(language: language).lowercased().contains(text)
                || capability.keywords.contains { $0.lowercased().contains(text) }
        }
    }

    var body: some View {
        List {
            Section {
                Button("editor.layer.none") {
                    onPick(nil)
                    dismiss()
                }
                .accessibilityIdentifier("ax.editor.capability.none")
            }
            if query.isEmpty {
                ForEach(own) { variable in
                    Section {
                        ForEach(variable.items) { item in
                            Button {
                                onPickOwn(item.id)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(verbatim: item.title).foregroundStyle(.primary)
                                    Spacer()
                                    if item.id == selected { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                                }
                            }
                            .accessibilityIdentifier("ax.editor.own.\(item.id)")
                        }
                    } header: {
                        Text(verbatim: variable.title)
                    }
                }
            }
            ForEach(Capabilities.groups) { group in
                let items = shown.filter { $0.group == group.id }
                if !items.isEmpty {
                    Section {
                        ForEach(items) { row($0) }
                    } header: {
                        Text(verbatim: group.title.resolved(language: language))
                    }
                }
            }
        }
        .searchable(text: $query)
        .navigationTitle("editor.layer.pick")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ capability: Capability) -> some View {
        Button {
            onPick(capability)
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: capability.title.resolved(language: language)).foregroundStyle(.primary)
                    if let note = capability.note(on: .ios) {
                        Text(verbatim: note).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                switch capability.support(on: .ios) {
                case .shortcut: Image(systemName: "square.on.square").foregroundStyle(.secondary)
                case .unsupported: Image(systemName: "nosign").foregroundStyle(.orange)
                default: EmptyView()
                }
                if capability.id == selected { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
        }
        .accessibilityIdentifier("ax.editor.capability.\(capability.id)")
    }
}

/// The layer editor's Live data and On tap sections (ADR-027).
/// Battery designs say why the number can differ from the status bar, and lead to the exact level (ADR-049).
struct BatteryAccuracySection: View {
    let model: EditorModel

    var body: some View {
        if DataRequirements.groups(for: model.design.spec).contains(.device) {
            Section {
                NavigationLink { BatteryAccuracyView() } label: {
                    Label("settings.battery.title", systemImage: "battery.75")
                }
                .accessibilityIdentifier("ax.editor.battery")
            } footer: {
                Text("editor.battery.footer")
            }
        }
    }
}

struct WiringSections: View {
    @Bindable var model: EditorModel
    let path: LayerEditing.Path
    private let language = RenderContext.preferredLanguage

    private var layer: Layer? { LayerEditing.layer(at: path, in: model.design.spec.layers) }

    @ViewBuilder private func title(_ capability: Capability?) -> some View {
        if let capability {
            Text(verbatim: capability.title.resolved(language: language))
        } else {
            Text("editor.layer.none")
        }
    }

    private var variables: [StateVariable] { model.design.spec.state ?? [] }

    private func readings(for kind: String) -> [CapabilityPicker.Own] {
        variables.map { variable in
            CapabilityPicker.Own(id: variable.key, title: model.variableName(variable.key), items: StateEditing.readings(of: variable, for: kind).map {
                .init(id: $0.binding, title: $0.title.resolved(language: language))
            })
        }.filter { !$0.items.isEmpty }
    }

    private var commands: [CapabilityPicker.Own] {
        variables.map { variable in
            CapabilityPicker.Own(id: variable.key, title: model.variableName(variable.key), items: StateEditing.commands(for: variable).map { .init(id: $0, title: $0) })
        }.filter { !$0.items.isEmpty }
    }

    private func show(_ id: String?) {
        guard let binding = model.layer(path) else { return }
        var changed = binding.wrappedValue
        Wiring.setBinding(id, on: &changed)
        binding.wrappedValue = changed
    }

    /// `state.cups.goal` in words: the variable's name and the reading's title.
    private func ownTitle(_ id: String?) -> String? {
        for variable in variables {
            if let reading = StateEditing.readings(of: variable).first(where: { $0.binding == id }) {
                return "\(model.variableName(variable.key)): \(reading.title.resolved(language: language))"
            }
        }
        return nil
    }

    var body: some View {
        if let layer, let kind = Wiring.bindableKind(layer) {
            let current = Wiring.binding(of: layer)
            Section {
                NavigationLink {
                    CapabilityPicker(capabilities: Wiring.bindings(for: kind), own: readings(for: kind), selected: current, onPickOwn: { show($0) },
                                     onPick: { show($0?.id) })
                } label: {
                    LabeledContent {
                        if let own = ownTitle(current) { Text(verbatim: own) } else { title(current.flatMap { Capabilities.binding($0) }) }
                    } label: {
                        Text("editor.layer.liveData")
                    }
                }
                .accessibilityIdentifier("ax.editor.layer.liveData")
            }
        }
        let existing = Wiring.button(over: path, in: model.design.spec)
        Section {
            NavigationLink {
                CapabilityPicker(capabilities: Capabilities.actions.filter { $0.id != "state.run" }, own: commands,
                                 selected: existing?.button.action.rawValue == "state.run" ? existing?.button.arg : existing?.button.action.rawValue,
                                 onPickOwn: { Wiring.setAction("state.run", arg: $0, over: path, in: &model.design.spec) },
                                 onPick: { Wiring.setAction($0?.id, over: path, in: &model.design.spec) })
            } label: {
                LabeledContent {
                    title(existing.flatMap { Capabilities.action($0.button.action.rawValue) })
                } label: {
                    Text("editor.layer.onTap")
                }
            }
            .accessibilityIdentifier("ax.editor.layer.onTap")
            if let existing, Capabilities.action(existing.button.action.rawValue)?.arg == "optional" {
                TextField("editor.layer.arg", text: Binding(get: {
                    Wiring.button(over: path, in: model.design.spec)?.button.arg ?? ""
                }, set: { value in
                    guard let current = Wiring.button(over: path, in: model.design.spec) else { return }
                    var button = current.button
                    button.arg = value.isEmpty ? nil : value
                    model.design.spec.layers[current.index].content = .button(button)
                }))
                .accessibilityIdentifier("ax.editor.layer.arg")
            }
        } footer: {
            if let existing, Capabilities.action(existing.button.action.rawValue)?.argFieldKind != nil {
                Text("editor.layer.onTap.field")
            }
        }
    }
}

/// Asks for what a saved design needs, right after saving it (ADR-027). Shortcuts are set up on
/// their first tap, not here.
@MainActor
enum WidgetPermissions {
    static func request(for specs: [WidgetSpec], live: LiveDataModel) async {
        var asked = Set<String>()
        for spec in specs {
            for permission in Capabilities.permissions(for: spec, on: .ios) where asked.insert(permission.id).inserted {
                switch permission.id {
                case "location":
                    if live.authorization == .notDetermined { live.requestLocation() }
                case "health":
                    if !live.healthAsked { await live.requestHealth() }
                case "calendar":
                    if EKEventStore.authorizationStatus(for: .event) == .notDetermined { _ = try? await EKEventStore().requestFullAccessToEvents() }
                case "reminders":
                    if EKEventStore.authorizationStatus(for: .reminder) == .notDetermined { _ = try? await EKEventStore().requestFullAccessToReminders() }
                case "mediaLibrary":
                    if MPMediaLibrary.authorizationStatus() == .notDetermined {
                        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                            MPMediaLibrary.requestAuthorization { _ in continuation.resume() }
                        }
                        live.observeMusic(true)
                        live.deviceEvent(.media)
                    }
                default:
                    break
                }
            }
        }
    }
}
