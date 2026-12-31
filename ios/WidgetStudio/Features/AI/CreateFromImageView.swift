import PhotosUI
import SwiftUI
import UIKit
import WidgetKitCore

/// Create from image (brief §5, §7.5, M5): pick an image → crop to the widget (ADR-024) → mode
/// and size → consent (once per provider) → generating (Cancel) → the result opens in the editor
/// (Regenerate) → Save puts it in My widgets. With several widgets, Create all makes one design
/// per widget (one request each, with progress and Stop). The image goes only to the provider the user chose, with their own key.
struct CreateFromImageView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(NetworkStatus.self) private var network
    @Environment(AppState.self) private var appState
    @Environment(DesignsModel.self) private var designs
    @Environment(ProStore.self) private var pro
    @State private var upgrade: UpgradeRequest?
    @State private var showExternal = false
    /// Switched off from the dashboard (ADR-053).
    @State private var pausedFeature: RemoteFeature?
    private func isPaused(_ feature: RemoteFeature) -> Bool {
        guard !RemoteModel.shared.controls.isOn(feature) else { return false }
        pausedFeature = feature
        return true
    }
    /// Crop step (ADR-024): the widgets found in `picked`, the chosen crop and its card shape.
    @State private var detected: [DetectedWidget] = []
    @State private var crop: CGRect?
    @State private var cardShape: WidgetCardShape?
    @State private var showCrop = false
    /// Create all: widgets waiting for consent, and the run's progress.
    @State private var pendingBatch: [DetectedWidget]?
    @State private var batch = BatchProgress()
    @State private var photoItem: PhotosPickerItem?
    /// Upright, ≤ 2048 px: preview and the photo a "Build around my photo" design keeps.
    @State private var picked: CGImage?
    @State private var isLoadingImage = false
    @State private var imageUnreadable = false
    @State private var options = GenerationOptions()
    @State private var initializedSize = false
    @State private var phase: Phase = .setup
    @State private var task: Task<Void, Never>?
    @State private var askConsent = false
    @State private var settings = AISettings.load()
    @State private var step: GenerationStep = .generating

    enum Phase {
        case setup
        case generating
        case failed(AIError)
        case result(design: SavedDesign, photo: CGImage?, layout: LayoutRepair)
        /// From another AI (ADR-023): no Regenerate.
        case imported(design: SavedDesign, layout: LayoutRepair)
        /// Create all (ADR-024).
        case batch
    }

    private let service = AIService()
    private let language = RenderContext.preferredLanguage
    /// UI tests (`-uiTestingStubAI`) use a generated sample instead of the photo library.
    private let offersSample = ProcessInfo.processInfo.arguments.contains("-uiTestingStubAI")

    var body: some View {
        switch phase {
        case .result(let design, let photo, let layout):
            EditorView(design: design, isNew: true, photo: photo, layout: layout, onRegenerate: generate)
                .id(design.id)
        case .imported(let design, let layout):
            EditorView(design: design, isNew: true, layout: layout)
                .id(design.id)
        default:
            NavigationStack {
                content
                    .navigationTitle("create.title")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("common.cancel") {
                                task?.cancel()
                                dismiss()
                            }
                            .accessibilityIdentifier("ax.create.close")
                        }
                    }
                    .paywall($upgrade)
                    .pausedAlert($pausedFeature)
                    .navigationDestination(isPresented: $showExternal) {
                        FeatureGate(feature: .externalAI, isSheet: false) {
                            ExternalAIView(size: options.size, words: options.mode.needsImage ? nil : options.instructions) { design, layout in
                                showExternal = false
                                phase = .imported(design: design, layout: layout)
                            }
                        }
                    }
            }
            .onAppear {
                settings = AISettings.load()
                if appState.createsFromWords {
                    appState.createsFromWords = false
                    options.mode = .describe
                }
            }
            .onChange(of: photoItem) { _, item in
                if let item { Task { await load(item) } }
            }
            .sheet(isPresented: $showCrop) {
                if let picked {
                    CropView(image: picked, detected: detected, onDone: applyCrop) { showCrop = false }
                        .interactiveDismissDisabled()
                }
            }
            .sheet(isPresented: $askConsent) {
                ConsentSheet(providerName: settings.providerName, sendsWords: !options.mode.needsImage) {
                    settings.setConsent(true, for: settings.provider)
                    settings.save()
                    askConsent = false
                    if let widgets = pendingBatch {
                        pendingBatch = nil
                        createAll(widgets)
                    } else {
                        generate()
                    }
                } onCancel: {
                    pendingBatch = nil
                    askConsent = false
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .generating:
            generatingView
        case .failed(let error):
            failedView(error)
        case .batch:
            batchView
        default:
            setupForm
        }
    }

    // MARK: Setup

    private var setupForm: some View {
        Form {
            Section {
                Picker("create.source", selection: Binding(get: { options.mode.needsImage }, set: { options.mode = $0 ? .recreate : .describe })) {
                    Text("create.source.image").tag(true)
                    Text("create.source.words").tag(false)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("ax.create.source")
            }
            .listRowBackground(Color.clear)
            if options.mode.needsImage {
                imageSection
                modeSection
            } else {
                wordsSection
            }
            Section("create.size") {
                Picker("create.size", selection: $options.size) {
                    Text("create.size.auto").tag(SizeChoice.auto)
                    Text("detail.size.small").tag(SizeChoice.small)
                    Text("detail.size.medium").tag(SizeChoice.medium)
                    Text("detail.size.large").tag(SizeChoice.large)
                    Text("detail.size.xlarge").tag(SizeChoice.xlarge)
                    Text("detail.size.circular").tag(SizeChoice.circular)
                    Text("detail.size.rectangular").tag(SizeChoice.rectangular)
                    Text("detail.size.inline").tag(SizeChoice.inline)
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("ax.create.size")
                .onAppear {
                    guard !initializedSize else { return }
                    initializedSize = true
                    if let family = appState.creationFamily { options.size = SizeChoice(rawValue: family.rawValue) ?? .auto }
                }
            }
            if options.mode.needsImage {
                Section("create.instructions") {
                    instructionsField("create.instructions.placeholder", lines: 2...5).accessibilityIdentifier("ax.create.instructions")
                }
            }
            Section {
                Button {
                    showExternal = true
                } label: {
                    Label("create.external.entry", systemImage: "arrow.down.doc")
                }
                .accessibilityIdentifier("ax.create.external")
            } footer: {
                Text("create.external.entry.footer")
            }
            Section {
                Button(action: start) {
                    Label("create.generate", systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                        .font(.headline)
                }
                .disabled((options.mode.needsImage ? picked == nil || isLoadingImage : !hasWords) || !network.isOnline)
                .accessibilityIdentifier("ax.create.generate")
                if !network.isOnline {
                    NoticeRow(symbol: "wifi.slash", title: "notice.offline.title", message: "notice.offline.body")
                        .accessibilityIdentifier("ax.create.offline")
                }
                if !service.hasKey {
                    Label("create.noKey", systemImage: "key")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    keyGuideLink
                    settingsLink
                }
            } footer: {
                Text("create.provider \(settings.providerName) \(settings.model)")
            }
        }
    }

    private var hasWords: Bool { !options.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var modeSection: some View {
        Section {
            Picker("create.mode", selection: $options.mode) {
                Text("create.mode.recreate").tag(GenerationMode.recreate)
                Text("create.mode.photo").tag(GenerationMode.photo)
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .accessibilityIdentifier("ax.create.mode")
        } header: {
            Text("create.mode")
        } footer: {
            Text(options.mode == .recreate ? LocalizedStringKey("create.mode.recreate.footer") : "create.mode.photo.footer")
        }
    }

    /// No image: the user's words are the request (ADR-061).
    private var wordsSection: some View {
        Section {
            instructionsField("create.words.placeholder", lines: 4...10).accessibilityIdentifier("ax.create.words")
        } header: {
            Text("create.words.title")
        } footer: {
            Text("create.words.footer")
        }
    }

    private func instructionsField(_ placeholder: LocalizedStringKey, lines: ClosedRange<Int>) -> some View {
        TextField(placeholder, text: $options.instructions, axis: .vertical)
            .lineLimit(lines)
            .onChange(of: options.instructions) { _, text in
                let limit = options.mode.maxInstructions
                if text.count > limit { options.instructions = String(text.prefix(limit)) }
            }
    }

    private var imageSection: some View {
        Section {
            if let picked {
                Image(decorative: cropped ?? picked, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 220)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("ax.create.image")
            }
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label(picked == nil ? LocalizedStringKey("create.pick") : "create.pick.change", systemImage: "photo.on.rectangle")
            }
            .accessibilityIdentifier("ax.create.pick")
            if picked != nil, !offersSample || !detected.isEmpty {
                Button {
                    showCrop = true
                } label: {
                    Label("create.crop.adjust", systemImage: "crop")
                }
                .accessibilityIdentifier("ax.create.crop")
            }
            if offersSample {
                Button {
                    picked = Self.sampleImage()
                } label: {
                    Label("create.sample", systemImage: "wand.and.stars")
                }
                .accessibilityIdentifier("ax.create.sample")
            }
            if isLoadingImage { ProgressView() }
            if imageUnreadable {
                Text("create.imageUnreadable").font(.footnote).foregroundStyle(.red)
            }
        } footer: {
            Text("create.pick.footer")
        }
    }

    private var keyGuideLink: some View {
        NavigationLink {
            FreeKeyGuideView()
                .onDisappear { settings = AISettings.load() }
        } label: {
            Label("create.getFreeKey", systemImage: "gift")
        }
        .accessibilityIdentifier("ax.create.keyGuide")
    }

    private var settingsLink: some View {
        NavigationLink {
            AISettingsView()
                .onDisappear { settings = AISettings.load() }
        } label: {
            Label("create.openSettings", systemImage: "gearshape")
        }
        .accessibilityIdentifier("ax.create.settings")
    }

    // MARK: Generating and errors

    private var generatingView: some View {
        VStack(spacing: 18) {
            Spacer()
            if options.mode.needsImage, let picked {
                Image(decorative: picked, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .opacity(0.6)
            }
            ProgressView()
                .controlSize(.large)
            Text(step == .reviewing ? LocalizedStringKey("create.reviewing") : "create.generating").font(.headline)
            Text(step == .reviewing ? LocalizedStringKey("create.reviewing.detail") : "create.generating.detail \(settings.providerName)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("common.cancel", role: .cancel) {
                task?.cancel()
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("ax.create.cancel")
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("ax.create.generating")
    }

    private func failedView(_ error: AIError) -> some View {
        Form {
            Section {
                AIErrorView(error: error, provider: settings.provider)
            } header: {
                Text("create.failed")
            }
            Section {
                Button {
                    generate()
                } label: {
                    Label("create.retry", systemImage: "arrow.clockwise")
                }
                .disabled(error == .noKey)
                .accessibilityIdentifier("ax.create.retry")
                Button {
                    phase = .setup
                } label: {
                    Label("create.back", systemImage: "slider.horizontal.3")
                }
                .accessibilityIdentifier("ax.create.back")
                if error == .noKey { keyGuideLink }
                if error.needsSettings { settingsLink }
            }
        }
    }

}

extension CreateFromImageView {
    // MARK: Actions

    private func load(_ item: PhotosPickerItem) async {
        isLoadingImage = true
        imageUnreadable = false
        defer { isLoadingImage = false }
        guard let data = try? await item.loadTransferable(type: Data.self), let image = AIImage.upright(data: data) else {
            imageUnreadable = true
            return
        }
        picked = image
        crop = nil
        cardShape = nil
        // Find the widget(s) off the main thread, then show the crop step (ADR-024).
        detected = await Task.detached(priority: .userInitiated) { WidgetDetector.detect(image) }.value
        showCrop = true
    }

    /// The part of the picked image the AI sees.
    private var cropped: CGImage? {
        guard let picked, let crop else { return nil }
        return WidgetDetector.crop(picked, to: crop)
    }

    private func applyCrop(_ choice: CropChoice) {
        showCrop = false
        switch choice {
        case .one(let rect, let shape, let size):
            crop = rect
            cardShape = shape
            if size != .auto, options.size == .auto { options.size = size }
        case .all(let widgets):
            startBatch(widgets)
        }
    }

    // MARK: Create all

    struct BatchProgress {
        var total = 0
        var current = 0
        var created = 0
        var failed: [DetectedWidget] = []
        var finished = false
        var lastError: AIError?
        /// Not started: Free has no place left (ADR-048).
        var waiting: [DetectedWidget] = []
    }

    private func startBatch(_ widgets: [DetectedWidget]) {
        guard !isPaused(.aiCreation) else { return }
        settings = AISettings.load()
        guard service.hasKey else {
            phase = .failed(.noKey)
            return
        }
        guard settings.hasConsent(for: settings.provider) else {
            pendingBatch = widgets
            askConsent = true
            return
        }
        createAll(widgets)
    }

    /// One request per widget, in order; each result is saved to My widgets. Stop cancels the
    /// request in flight and keeps what was made.
    private func createAll(_ widgets: [DetectedWidget]) {
        guard let picked else { return }
        task?.cancel()
        batch = BatchProgress(total: widgets.count)
        phase = .batch
        let base = options
        let language = language
        task = Task {
            for (index, widget) in widgets.enumerated() {
                if Task.isCancelled { break }
                await pro.ready()
                // Before the request, so the user's key isn't spent on a widget that can't be kept.
                guard designs.access.newDesigns() == .allow else {
                    batch.waiting = Array(widgets[index...])
                    break
                }
                batch.current = index
                guard let image = WidgetDetector.crop(picked, to: widget.rect), let prepared = AIImage.prepare(image: image) else {
                    batch.failed.append(widget)
                    continue
                }
                var options = base
                options.mode = .recreate
                if base.size == .auto { options.size = widget.suggestedSize(imageWidth: picked.width) }
                options.detectedCard = widget.shape
                options.cropped = true
                options.wallpaperColor = WidgetDetector.wallpaperColor(picked, around: widget.rect)
                do {
                    let generated = try await WidgetGenerator(service: service).generate(image: prepared, options: options)
                    try designs.save(generated.design(language: language), newPhoto: nil)
                    batch.created += 1
                } catch is AccessDenied {
                    batch.waiting = Array(widgets[index...])
                    break
                } catch AIError.cancelled {
                    break
                } catch {
                    batch.failed.append(widget)
                    batch.lastError = error as? AIError
                }
            }
            batch.finished = true
        }
    }

    private var batchView: some View {
        VStack(spacing: 18) {
            if batch.finished {
                Image(systemName: batch.created > 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(batch.created > 0 ? Color.green : Color.orange)
                Text("create.batch.done \(batch.created) \(batch.total)")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                if !batch.waiting.isEmpty {
                    Text("create.batch.full \(batch.waiting.count)").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("pro.upgrade") {
                        let waiting = batch.waiting
                        upgrade = UpgradeRequest(.designLimit) { createAll(waiting) }
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("ax.create.batch.upgrade")
                }
                if !batch.failed.isEmpty {
                    Text("create.batch.failed \(batch.failed.count)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("bulk.retry") { createAll(batch.failed) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("ax.create.batch.retry")
                }
                Button {
                    dismiss()
                    appState.tab = .myWidgets
                } label: {
                    Text("create.batch.show").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("ax.create.batch.show")
            } else {
                ProgressView(value: Double(batch.current), total: Double(max(batch.total, 1)))
                Text("create.batch.progress \(batch.current + 1) \(batch.total)")
                    .font(.headline)
                Text("create.batch.note")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button(role: .destructive) {
                    task?.cancel()
                } label: {
                    Text("create.batch.stop").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("ax.create.batch.stop")
            }
        }
        .padding(24)
        .frame(maxHeight: .infinity)
    }

    /// Checks the key and the consent for this provider, then generates.
    private func start() {
        guard !isPaused(.aiCreation) else { return }
        settings = AISettings.load()
        guard service.hasKey else {
            phase = .failed(.noKey)
            return
        }
        // UI tests use a stub provider, but still go through the consent sheet.
        guard settings.hasConsent(for: settings.provider) else {
            askConsent = true
            return
        }
        generate()
    }

    /// Runs (or re-runs, for Regenerate) with the same image and options.
    private func generate() {
        let source = options.mode.needsImage ? picked : nil
        let prepared = source.flatMap { AIImage.prepare(image: cropped ?? $0) }
        guard prepared != nil || !options.mode.needsImage else {
            phase = .setup
            return
        }
        task?.cancel()
        phase = .generating
        var options = options
        options.detectedCard = source == nil ? nil : cardShape
        options.cropped = source != nil && crop != nil
        // Without a crop, the image's edges give the wallpaper color.
        options.wallpaperColor = source.flatMap { WidgetDetector.wallpaperColor($0, around: crop ?? .null) }
        let language = language
        step = .generating
        // "High quality (2 requests)": render the result and let the model correct it once (ADR-019). The review compares it with the
        // image; a widget made from words has none, and a second look only cost a request and made one worse (ADR-066).
        let photo = options.mode == .photo ? source : nil
        var review: SpecRenderer?
        if source != nil, settings.usesHighQuality(for: settings.provider) {
            review = { spec, colors in
                await MainActor.run { () -> PreparedImage? in
                    guard let image = SpecSnapshot.render(spec, colors: colors, language: "en", userImage: photo) else { return nil }
                    return AIImage.prepare(image: image)
                }
            }
        }
        task = Task {
            do {
                let generated = try await WidgetGenerator(service: service).generate(image: prepared, options: options, review: review) { next in
                    Task { @MainActor in step = next }
                }
                let design = generated.design(language: language)
                var photo: CGImage?
                if options.mode == .photo, let source, let slot = design.imageLayer {
                    photo = ImageProcessing.prepare(source, frame: slot.frame, layer: slot.layer)
                }
                phase = .result(design: design, photo: photo, layout: generated.layout)
            } catch AIError.cancelled {
                phase = .setup
            } catch let error as AIError {
                phase = .failed(error)
            } catch {
                phase = .failed(.network)
            }
        }
    }

    /// A widget-like sample for UI tests (no photo library on CI Simulators).
    static func sampleImage() -> CGImage? {
        let size = CGSize(width: 600, height: 600)
        return UIGraphicsImageRenderer(size: size, format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return format
        }()).image { context in
            UIColor(red: 0.06, green: 0.08, blue: 0.1, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 120).fill()
            UIColor(red: 1, green: 0.35, blue: 0.21, alpha: 1).setFill()
            context.fill(CGRect(x: 120, y: 420, width: 360, height: 40))
        }.cgImage
    }
}

/// Asked before the first image goes to a provider (brief §5 step 3); revocable in Settings → AI.
struct ConsentSheet: View {
    let providerName: String
    /// Words and a design's layout instead of an image (ADR-061).
    var sendsWords = false
    let onAllow: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "paperplane.circle.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(Color.accentColor)
                    Text(sendsWords ? LocalizedStringKey("create.consent.words.body \(providerName)") : "create.consent.body \(providerName)")
                        .font(.body)
                    Label(sendsWords ? LocalizedStringKey("create.consent.words.points") : "create.consent.points",
                          systemImage: sendsWords ? "lock.doc" : "photo.badge.checkmark")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Label("create.consent.revoke", systemImage: "hand.raised")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button(action: onAllow) {
                        Text(sendsWords ? LocalizedStringKey("create.consent.words.allow") : "create.consent.allow")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 8)
                    .accessibilityIdentifier("ax.create.consent.allow")
                }
                .padding(20)
            }
            .navigationTitle(sendsWords ? LocalizedStringKey("create.consent.words.title") : "create.consent.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel", action: onCancel)
                        .accessibilityIdentifier("ax.create.consent.cancel")
                }
            }
        }
    }
}
