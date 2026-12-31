import AppIntents
import SwiftUI
import WidgetKit
import WidgetKitCore

/// Settings → Control Center and Action Button (ADR-063): which one of the saved widgets' buttons is offered outside them.
struct QuickActionView: View {
    @Environment(DesignsModel.self) private var designs
    @State private var chosen = QuickActions.load()
    private let language = RenderContext.preferredLanguage

    private var actions: [QuickAction] { QuickActions.all(in: designs.designs, language: language) }

    var body: some View {
        Form {
            Section {
                if actions.isEmpty {
                    Text("settings.control.empty").foregroundStyle(.secondary)
                } else {
                    row(nil)
                    ForEach(actions) { row($0) }
                }
            } footer: {
                Text("settings.control.footer")
            }
            Section("settings.control.how") {
                if #available(iOS 18.0, *) {
                    Label("settings.control.how.center", systemImage: "switch.2")
                } else {
                    Label("settings.control.how.old", systemImage: "square.stack.3d.up")
                }
                Label("settings.control.how.action", systemImage: "button.programmable")
                if !AppGroupResolver.resolve().isShared {
                    Label("settings.control.group", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            .font(.subheadline)
        }
        .navigationTitle("settings.control.title")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ action: QuickAction?) -> some View {
        Button {
            chosen = action
            try? QuickActions.save(action)
            if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: action?.symbol ?? "nosign").foregroundStyle(Color.accentColor).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    if let action {
                        Text(verbatim: action.title.resolved(language: language)).foregroundStyle(.primary)
                        Text(verbatim: action.design).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("settings.control.none").foregroundStyle(.primary)
                    }
                }
                Spacer()
                if chosen?.id == action?.id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
        }
        .accessibilityIdentifier("ax.settings.control.\(action?.run ?? "none")")
    }
}

/// A button of a saved widget, as Shortcuts lists it.
struct QuickActionEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "settings.control.intent.button")
    static var defaultQuery = QuickActionQuery()

    let id: String
    let title: String
    let design: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(design)") }

    init(_ action: QuickAction) {
        id = action.id
        title = action.title.resolved(language: RenderContext.preferredLanguage)
        design = action.design
    }

    static func actions() -> [QuickAction] { QuickActions.all(in: SharedStore().designs(), language: RenderContext.preferredLanguage) }
}

struct QuickActionQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [QuickActionEntity] {
        QuickActionEntity.actions().filter { identifiers.contains($0.id) }.map { QuickActionEntity($0) }
    }

    func suggestedEntities() async throws -> [QuickActionEntity] { QuickActionEntity.actions().map { QuickActionEntity($0) } }
}

/// The Shortcuts action, which also works on the Action Button and in automations: any button of any saved widget, or the one
/// picked in Settings.
struct RunWidgetButtonIntent: AppIntent {
    static var title: LocalizedStringResource = "settings.control.intent"
    static var description = IntentDescription("settings.control.intent.about")
    static var openAppWhenRun = false

    @Parameter(title: "settings.control.intent.button")
    var button: QuickActionEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("settings.control.intent \(\.$button)")
    }

    func perform() async throws -> some IntentResult {
        let chosen = button.flatMap { picked in QuickActionEntity.actions().first { $0.id == picked.id } } ?? (button == nil ? QuickActions.load() : nil)
        guard let chosen, try QuickActions.run(chosen, designs: SharedStore().designs()) else { throw MissingButton() }
        await RefreshEngine.changed([.app], reason: "shortcut button")
        if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
        return .result()
    }

    struct MissingButton: Error, CustomLocalizedStringResourceConvertible {
        var localizedStringResource: LocalizedStringResource { "settings.control.intent.missing" }
    }
}
