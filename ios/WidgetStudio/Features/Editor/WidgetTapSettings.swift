import SwiftUI
import WidgetKitCore

/// "On tap" for a Lock Screen widget (ADR-043): which app, link or action a tap on it opens.
struct WidgetTapSection: View {
    let model: EditorModel
    private let language = RenderContext.preferredLanguage

    private var action: String? { WidgetTap.action(in: model.design.spec) }
    private var field: FieldSpec? { WidgetTap.field(in: model.design.spec) }

    /// The app picked from the list, by its link.
    private var app: AppLink? {
        guard action == "open.deeplink", let field else { return nil }
        return AppLink.named(model.plain(field).wrappedValue)
    }

    var body: some View {
        Section {
            NavigationLink {
                WidgetTapPicker(model: model, action: action, app: app)
            } label: {
                LabeledContent {
                    current
                } label: {
                    Label("editor.layer.onTap", systemImage: "hand.tap")
                }
            }
            .accessibilityIdentifier("ax.editor.tap")
            if let field, app == nil {
                TextField(text: model.plain(field), prompt: placeholder(field)) { Text("editor.tap.value") }
                    .keyboardType(field.type == .url ? .URL : field.type == .text ? .phonePad : .default)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .environment(\.layoutDirection, field.type == .shortcut && language.hasPrefix("ar") ? .rightToLeft : .leftToRight)
                    .accessibilityIdentifier("ax.editor.tap.value")
            }
        } footer: {
            if action == "open.deeplink", app == nil {
                Text("editor.tap.link.footer")
            } else {
                Text("editor.tap.footer")
            }
        }
    }

    @ViewBuilder private var current: some View {
        if let app {
            Text(verbatim: app.title(language: language))
        } else if let action, let capability = Capabilities.action(action) {
            Text(verbatim: capability.title.resolved(language: language))
        } else {
            Text("editor.tap.studio")
        }
    }

    private func placeholder(_ field: FieldSpec) -> Text {
        switch field.type {
        case .shortcut: Text("editor.shortcut.placeholder")
        case .url: Text(verbatim: action == "open.deeplink" ? "spotify://" : "https://")
        default: Text(verbatim: "+20")
        }
    }
}

/// Well-known apps first, then a link of the user's own, then the catalog's other actions.
struct WidgetTapPicker: View {
    @Environment(\.dismiss) private var dismiss
    let model: EditorModel
    let action: String?
    let app: AppLink?
    @State private var query = ""
    private let language = RenderContext.preferredLanguage

    private var text: String { query.trimmingCharacters(in: .whitespaces).lowercased() }

    private func matching(_ links: [AppLink]) -> [AppLink] {
        text.isEmpty ? links : links.filter { $0.matches(text) }
    }

    private func matching(_ all: [Capability]) -> [Capability] {
        guard !text.isEmpty else { return all }
        return all.filter { capability in
            capability.title.resolved(language: language).lowercased().contains(text)
                || capability.keywords.contains { $0.lowercased().contains(text) }
        }
    }

    var body: some View {
        let system = matching(WidgetTap.systemApps), apple = matching(AppLink.apple)
        let actions = matching(WidgetTap.actions(for: model.design.spec.family))
        List {
            if text.isEmpty {
                Section {
                    row(Text("editor.tap.studio"), isSelected: action == nil) { model.setTap(nil) }
                        .accessibilityIdentifier("ax.editor.tap.studio")
                }
            }
            if !system.isEmpty || !apple.isEmpty {
                Section("editor.tap.apple") {
                    ForEach(system) { actionRow($0) }
                    ForEach(apple) { appRow($0) }
                }
            }
            Section("editor.tap.apps") {
                ForEach(matching(AppLink.others)) { appRow($0) }
                row(Text("editor.tap.otherApp"), isSelected: action == "open.deeplink" && app == nil) {
                    // Keep a link typed before.
                    if action != "open.deeplink" || app != nil { model.setTap("open.deeplink") }
                }
                .accessibilityIdentifier("ax.editor.tap.other")
            }
            if !actions.isEmpty {
                Section("editor.tap.actions") {
                    ForEach(actions) { actionRow($0) }
                }
            }
        }
        .searchable(text: $query)
        .navigationTitle("editor.layer.onTap")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func appRow(_ link: AppLink) -> some View {
        row(Text(verbatim: link.title(language: language)), isSelected: app == link) { model.setTap("open.deeplink", value: link.url) }
            .accessibilityIdentifier("ax.editor.tap.app.\(link.name)")
    }

    private func actionRow(_ capability: Capability) -> some View {
        row(Text(verbatim: capability.title.resolved(language: language)), isSelected: action == capability.id) {
            if action != capability.id { model.setTap(capability.id) }
        }
        .accessibilityIdentifier("ax.editor.tap.\(capability.id)")
    }

    private func row(_ title: Text, isSelected: Bool, pick: @escaping () -> Void) -> some View {
        Button {
            pick()
            dismiss()
        } label: {
            HStack {
                title.foregroundStyle(.primary)
                Spacer()
                if isSelected { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
