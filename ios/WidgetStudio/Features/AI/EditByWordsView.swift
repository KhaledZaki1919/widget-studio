import SwiftUI
import UIKit
import WidgetKitCore

/// "Change it by words" (ADR-061): the user says what to change, the design comes back as a proposal beside the one they have,
/// with what changed and what would be lost. Accepting is one step the editor can undo; nothing is saved here.
/// Without a key, the same request is copied to another AI and its answer pasted.
struct EditByWordsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(NetworkStatus.self) private var network
    let design: SavedDesign
    let image: CGImage?
    let language: String
    let onAccept: (DesignRevision) -> Void

    @State private var wish = ""
    @State private var phase: Phase = .asking
    @State private var task: Task<Void, Never>?
    @State private var askConsent = false
    @State private var settings = AISettings.load()
    @State private var copied = false
    @State private var importError: ExternalAI.ImportError?
    @State private var pausedFeature: RemoteFeature?

    private enum Phase {
        case asking
        case working
        case failed(AIError)
        case proposal(DesignRevision)
    }

    private let service = AIService()

    var body: some View {
        NavigationStack {
            Form {
                switch phase {
                case .proposal(let revision):
                    proposal(revision)
                default:
                    request
                }
            }
            .navigationTitle("editor.words.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") {
                        task?.cancel()
                        dismiss()
                    }
                    .accessibilityIdentifier("ax.words.close")
                }
            }
            .pausedAlert($pausedFeature)
            .sheet(isPresented: $askConsent) {
                ConsentSheet(providerName: settings.providerName, sendsWords: true) {
                    settings.setConsent(true, for: settings.provider)
                    settings.save()
                    askConsent = false
                    run()
                } onCancel: {
                    askConsent = false
                }
                .presentationDetents([.medium, .large])
            }
        }
        .onDisappear { task?.cancel() }
    }

    private var isWorking: Bool { if case .working = phase { true } else { false } }
    private var trimmed: String { wish.trimmingCharacters(in: .whitespacesAndNewlines) }

    @ViewBuilder private var request: some View {
        Section {
            TextField("editor.words.placeholder", text: $wish, axis: .vertical)
                .lineLimit(3...8)
                .onChange(of: wish) { _, text in
                    if text.count > GenerationMode.edit.maxInstructions { wish = String(text.prefix(GenerationMode.edit.maxInstructions)) }
                }
                .disabled(isWorking)
                .accessibilityIdentifier("ax.words.text")
            if isWorking {
                HStack {
                    ProgressView()
                    Text("editor.words.working")
                    Spacer()
                    Button("common.cancel") { task?.cancel() }.accessibilityIdentifier("ax.words.stop")
                }
            } else {
                Button(action: start) {
                    Label("editor.words.run", systemImage: "sparkles").font(.headline).frame(maxWidth: .infinity)
                }
                .disabled(trimmed.isEmpty || !network.isOnline)
                .accessibilityIdentifier("ax.words.run")
            }
            if !network.isOnline {
                NoticeRow(symbol: "wifi.slash", title: "notice.offline.title", message: "notice.offline.body")
            }
        } footer: {
            Text("editor.words.footer")
        }
        if case .failed(let error) = phase {
            Section("create.failed") {
                AIErrorView(error: error, provider: settings.provider)
                if error == .noKey {
                    NavigationLink { FreeKeyGuideView().onDisappear { settings = AISettings.load() } } label: { Label("create.getFreeKey", systemImage: "gift") }
                }
                if error.needsSettings {
                    NavigationLink { AISettingsView().onDisappear { settings = AISettings.load() } } label: { Label("create.openSettings", systemImage: "gearshape") }
                }
            }
        }
        if RemoteModel.shared.controls.isOn(.externalAI) { external }
    }

    /// Any other AI: copy the request, paste the answer.
    private var external: some View {
        Section {
            Button {
                UIPasteboard.general.string = ExternalAI.revisionRequest(design: design, wish: trimmed)
                copied = true
            } label: {
                Label(copied ? LocalizedStringKey("create.external.copied") : "editor.words.copy", systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc")
            }
            .disabled(trimmed.isEmpty)
            .accessibilityIdentifier("ax.words.copy")
            Button {
                do {
                    phase = .proposal(try ExternalAI.revision(of: design, from: UIPasteboard.general.string ?? ""))
                    importError = nil
                } catch {
                    importError = error as? ExternalAI.ImportError ?? .noJSON
                }
            } label: {
                Label("editor.words.paste", systemImage: "doc.on.clipboard")
            }
            .accessibilityIdentifier("ax.words.paste")
            if let importError {
                Label(ExternalAIView.message(importError), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Button("create.external.copyFix") { UIPasteboard.general.string = ExternalAI.fixRequest(for: importError) }
            }
        } header: {
            Text("editor.words.external")
        }
    }

    @ViewBuilder private func proposal(_ revision: DesignRevision) -> some View {
        Section {
            preview("editor.words.before", design)
            preview("editor.words.after", revision.design)
        }
        if !revision.lost.isEmpty {
            Section {
                Label {
                    Text("editor.words.lost \(revision.lost.map { StateEditing.name(of: $0, in: design, language: RenderContext.preferredLanguage) }.joined(separator: "، "))")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .foregroundStyle(.orange)
                .accessibilityIdentifier("ax.words.lost")
            }
        }
        Section("editor.words.changes") {
            if revision.changes.isEmpty { Text("editor.words.changes.none").foregroundStyle(.secondary) }
            ForEach(Array(revision.changes.enumerated()), id: \.offset) { _, change in
                Label { Text(verbatim: change) } icon: { Image(systemName: "checkmark") }
            }
        }
        Section {
            Button {
                onAccept(revision)
                dismiss()
            } label: {
                Text("editor.words.accept").font(.headline).frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("ax.words.accept")
            Button("editor.words.again") { phase = .asking }
                .accessibilityIdentifier("ax.words.again")
        } footer: {
            Text("editor.words.accept.footer")
        }
    }

    private func preview(_ title: LocalizedStringKey, _ shown: SavedDesign) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            DesignPreview(design: shown, image: image, language: language)
                .frame(maxHeight: 190)
                .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 4)
    }

    private func start() {
        guard RemoteModel.shared.controls.isOn(.aiCreation) else {
            pausedFeature = .aiCreation
            return
        }
        settings = AISettings.load()
        guard service.hasKey else {
            phase = .failed(.noKey)
            return
        }
        guard settings.hasConsent(for: settings.provider) else {
            askConsent = true
            return
        }
        run()
    }

    private func run() {
        task?.cancel()
        phase = .working
        let wish = trimmed
        task = Task {
            do {
                phase = .proposal(try await WidgetGenerator(service: service).revise(design, wish: wish))
            } catch AIError.cancelled {
                phase = .asking
            } catch {
                phase = .failed(error as? AIError ?? .network)
            }
        }
    }
}
