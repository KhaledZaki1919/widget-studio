import SwiftUI
import WidgetKitCore

/// Shows `content`, or a calm explanation while the dashboard has the feature switched off (ADR-053).
struct FeatureGate<Content: View>: View {
    let feature: RemoteFeature
    /// A sheet brings its own navigation bar and Done button; a pushed screen has them.
    var isSheet = true
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss
    /// Decided when the screen opens: work in progress is never pulled away.
    @State private var opened: FeatureStatus?

    var body: some View {
        Group {
            switch opened ?? RemoteModel.shared.controls.status(feature) {
            case .available:
                content()
            case .paused(let message) where isSheet:
                NavigationStack {
                    FeaturePausedView(message: message)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("common.done") { dismiss() }.accessibilityIdentifier("ax.control.done")
                            }
                        }
                }
            case .paused(let message):
                FeaturePausedView(message: message)
            }
        }
        .onAppear { if opened == nil { opened = RemoteModel.shared.controls.status(feature) } }
    }
}

struct FeaturePausedView: View {
    let message: RemoteConfiguration.Text?

    var body: some View {
        ContentUnavailableView {
            Label("control.paused.title", systemImage: "pause.circle")
        } description: {
            if let message, !message.isEmpty {
                Text(verbatim: message.resolved(language: RenderContext.preferredLanguage))
            } else {
                Text("control.paused.body")
            }
        }
        .accessibilityIdentifier("ax.control.paused")
    }
}

extension View {
    /// The same explanation as an alert, for a button whose feature is off.
    func pausedAlert(_ feature: Binding<RemoteFeature?>) -> some View {
        alert("control.paused.title", isPresented: Binding(get: { feature.wrappedValue != nil }, set: { if !$0 { feature.wrappedValue = nil } })) {
            Button("common.ok", role: .cancel) {}
        } message: {
            if let paused = feature.wrappedValue { Text(verbatim: RemoteModel.shared.controls.pausedText(paused)) }
        }
    }
}

extension RemoteControls {
    /// The owner's message for a paused feature, or the standard sentence.
    func pausedText(_ feature: RemoteFeature) -> String {
        if case .paused(let message?) = status(feature), !message.isEmpty { return message.resolved(language: RenderContext.preferredLanguage) }
        return String(localized: "control.paused.body")
    }
}

/// Maintenance and update notices at the top of the gallery. They inform; nothing is blocked.
struct RemoteNotices: View {
    @Environment(\.openURL) private var openURL
    private var remote: RemoteModel { .shared }
    private let language = RenderContext.preferredLanguage

    var body: some View {
        let configuration = remote.controls.configuration
        if configuration.maintenance.active {
            card("wrench.and.screwdriver", .orange) {
                Text("control.maintenance.title").font(.headline)
                Text(verbatim: configuration.maintenance.message.resolved(language: language)).font(.subheadline)
            }
            .accessibilityIdentifier("ax.control.maintenance")
        }
        if case .optional(let version)? = remote.controls.updateNotice, remote.dismissedUpdate != version {
            card("arrow.down.app", .blue) {
                Text("control.update.title \(version)").font(.headline)
                UpdateNotes(update: configuration.update)
                HStack(spacing: 12) {
                    if let url = configuration.update.url.flatMap(RemoteConfiguration.storeURL) {
                        Button("control.update.open") { openURL(url) }.buttonStyle(.borderedProminent)
                    }
                    Button("control.update.later") { remote.dismissUpdate(version) }.buttonStyle(.bordered)
                }
            }
            .accessibilityIdentifier("ax.control.update")
        }
    }

    private func card(_ symbol: String, _ color: Color, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) { content() }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(uiColor: .secondarySystemGroupedBackground)))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
    }
}

private struct UpdateNotes: View {
    let update: RemoteConfiguration.Update

    var body: some View {
        if !update.notes.isEmpty {
            Text(verbatim: update.notes.resolved(language: RenderContext.preferredLanguage)).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

/// A critical update: a sheet once per launch. "Later" always leads to the app, so saved widgets stay within reach.
struct CriticalUpdateView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let version: String
    private var update: RemoteConfiguration.Update { RemoteModel.shared.controls.configuration.update }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.arrow.circlepath").font(.system(size: 44)).foregroundStyle(.orange).accessibilityHidden(true)
                Text("control.critical.title").font(.title2.weight(.bold)).multilineTextAlignment(.center)
                Text("control.critical.body \(version)").font(.subheadline).multilineTextAlignment(.center)
                UpdateNotes(update: update)
                if let url = update.url.flatMap(RemoteConfiguration.storeURL) {
                    Button { openURL(url) } label: { Text("control.update.open").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("ax.control.critical.open")
                }
                Button { dismiss() } label: { Text("control.update.later").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("ax.control.critical.later")
            }
            .controlSize(.large)
            .padding(24)
        }
        .presentationDetents([.medium, .large])
    }
}
