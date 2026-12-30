import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WidgetKitCore

/// The editor (brief §7.3, M3): a live preview at real size above every field the template
/// defines, theme, colors, photo and the layer editor (M6.1). Save validates the design and puts
/// it in My widgets. AI results say when their layout was fixed or still needs the layer editor
/// (ADR-022).
struct EditorView: View {
    @Environment(DesignsModel.self) private var designs
    @Environment(AppState.self) private var appState
    @Environment(LiveDataModel.self) private var live
    @Environment(\.dismiss) private var dismiss
    @State private var trial = WidgetStates()
    @State private var testingState = false
    @State private var showsWallpaper = false
    @State private var confirmingDelete = false
    @State private var model: EditorModel
    @State private var saveError: String?
    @Environment(ProStore.self) private var pro
    @State private var upgrade: UpgradeRequest?
    @State private var sharing: ShareDraft?
    @State private var isSaving = false
    /// Just imported: the fields the user still has to fill (ADR-048); nil otherwise.
    private let imported: [FieldSpec]?

    /// The design as it is now, edits included, with its photo.
    private struct ShareDraft: Identifiable {
        let id = UUID()
        let design: SavedDesign
        let photo: Data?
    }

    /// Shown for AI results (M5): a new design from the same image and options.
    private let onRegenerate: (() -> Void)?
    /// AI results (ADR-022): what the local layout fix did.
    private let layout: LayoutRepair

    init(design: SavedDesign, isNew: Bool, photo: CGImage? = nil, layout: LayoutRepair = .clean,
         imported: [FieldSpec]? = nil, onRegenerate: (() -> Void)? = nil) {
        _model = State(initialValue: EditorModel(design: design, isNew: isNew, photo: photo))
        self.layout = layout
        self.imported = imported
        self.onRegenerate = onRegenerate
    }

    /// The editor's four areas (2026-12 redesign): what it shows, how it looks, its layers, the rest.
    enum Pane: String, CaseIterable, Identifiable {
        case content, style, layers, more
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .content: "editor.pane.content"
            case .style: "editor.pane.style"
            case .layers: "editor.pane.layers"
            case .more: "editor.pane.more"
            }
        }
    }

    @State private var pane: Pane = .content

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            VStack(spacing: 0) {
                stage
                Picker("editor.pane", selection: $pane) {
                    ForEach(Pane.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .accessibilityIdentifier("ax.editor.pane")
                Form {
                    layoutSection
                    switch pane {
                    case .content: contentPane
                    case .style:
                        if model.design.spec.family.isLockScreen {
                            Text(model.previewLanguage == "ar" ? "يحدّد النظام لون شاشة القفل وخلفيتها." : "iOS sets the Lock Screen tint and background.")
                        } else {
                            appearanceSection
                        }
                        ProStyleSection(model: model)
                    case .layers: layersSection
                    case .more: morePane
                    }
                    issuesSection
                }
                .contentMargins(.top, 4, for: .scrollContent)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(model.isNew ? Text("editor.title.new") : Text("editor.title.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { dismiss() }
                        .accessibilityIdentifier("ax.editor.cancel")
                }
                ToolbarItemGroup(placement: .principal) {
                    // ADR-032: undo and redo every change in the editor.
                    HStack(spacing: 18) {
                        Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                            .disabled(!model.history.canUndo)
                            .accessibilityLabel(Text("canvas.undo"))
                            .accessibilityIdentifier("ax.editor.undo")
                        Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                            .disabled(!model.history.canRedo)
                            .accessibilityLabel(Text("canvas.redo"))
                            .accessibilityIdentifier("ax.editor.redo")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: share) { Image(systemName: "square.and.arrow.up") }
                        .disabled(!model.canSave)
                        .accessibilityLabel(Text("share.widget"))
                        .accessibilityIdentifier("ax.editor.share")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.save", action: save)
                        .fontWeight(.semibold)
                        .disabled(!model.canSave || isSaving)
                        .accessibilityIdentifier("ax.editor.save")
                }
            }
            .confirmationDialog("mywidgets.delete.title", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("mywidgets.delete.confirm", role: .destructive) {
                    designs.delete(model.design)
                    dismiss()
                }
            }
            .paywall($upgrade)
            .sheet(item: $sharing) { draft in
                FeatureGate(feature: .widgetExport) { ShareDesignView(design: draft.design, photo: draft.photo, language: RenderContext.preferredLanguage) }
            }
            .sheet(isPresented: $showsWallpaper) { WallpaperBackgroundView(model: model) }
            .onChange(of: model.photoItem) { _, item in
                if let item { Task { await model.loadPhoto(item) } }
            }
            .alert("editor.saveFailed", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("common.ok", role: .cancel) {}
            } message: {
                Text(verbatim: saveError ?? "")
            }
        }
    }

    // MARK: Panes

    /// Name, the template's fields and the photo.
    @ViewBuilder private var contentPane: some View {
        @Bindable var model = model
        if let imported {
            Section {
                Label("import.done", systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).accessibilityIdentifier("ax.editor.imported")
                if !imported.isEmpty {
                    Label { Text("import.setup \(imported.map { $0.label.resolved(language: RenderContext.preferredLanguage) }.joined(separator: "، "))") } icon: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .font(.subheadline)
                }
                if model.hasPhoto, model.newPhoto == nil, model.design.imageFile == nil {
                    Label("import.missingPhoto", systemImage: "photo.badge.exclamationmark").font(.subheadline).foregroundStyle(.orange)
                }
            }
            PlacementGuide(families: [model.design.spec.family])
        }
        if let onRegenerate {
            Section {
                Button(action: onRegenerate) {
                    Label("create.regenerate", systemImage: "arrow.clockwise")
                }
                .accessibilityIdentifier("ax.editor.regenerate")
            } footer: {
                Text("create.regenerate.footer")
            }
        }
        Section("editor.name") {
            TextField("editor.name", text: $model.design.name)
                .accessibilityIdentifier("ax.editor.name")
        }
        if let variables = model.design.spec.state, !variables.isEmpty {
            variableControls(variables)
        }
        if model.isLockScreen { WidgetTapSection(model: model) }
        if model.hasPhoto { photoSection }
        if !model.editableFields.isEmpty {
            Section("editor.fields") {
                ForEach(model.editableFields, id: \.key) { field in
                    FieldEditor(field: field, model: model)
                }
            }
        }
        InteractiveSection(model: model)
        BatteryAccuracySection(model: model)
    }

    @ViewBuilder private func variableControls(_ variables: [StateVariable]) -> some View {
        let ar = model.previewLanguage == "ar"
        Section(ar ? "المتغيرات" : "Variables") {
            ForEach(variables.indices, id: \.self) { index in
                let item = variables[index]
                DisclosureGroup(item.key) {
                    if let formula = item.formula {
                        TextField(ar ? "المعادلة" : "Formula", text: Binding(get: { formula }, set: { model.design.spec.state?[index].formula = $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    } else {
                        TextField(ar ? "القيمة الأولية" : "Initial value", value: Binding(
                            get: { item.initial }, set: { model.design.spec.state?[index].initial = $0 }), format: .number)
                            .keyboardType(.numbersAndPunctuation)
                        if let goal = item.goal ?? item.max, goal > 0 {
                            TextField(ar ? "الهدف" : "Goal", value: Binding(get: { goal }, set: { model.design.spec.state?[index].goal = $0 }), format: .number)
                                .keyboardType(.decimalPad)
                            Text((ar ? "الهدف " : "Goal ") + goal.formatted())
                        }
                        Picker(ar ? "التصفير" : "Reset", selection: Binding(get: { item.reset }, set: { model.design.spec.state?[index].reset = $0 })) {
                            Text(ar ? "أبدًا" : "Never").tag(StateVariable.Reset.never)
                            Text(ar ? "يومي" : "Daily").tag(StateVariable.Reset.daily)
                            Text(ar ? "أسبوعي" : "Weekly").tag(StateVariable.Reset.weekly)
                            Text(ar ? "شهري" : "Monthly").tag(StateVariable.Reset.monthly)
                        }
                    }
                }
            }
        }
        Section(ar ? "تجربة بدون حفظ" : "Try without saving") {
            ForEach(model.design.spec.layers.indices, id: \.self) { index in
                if case .button(let button) = model.design.spec.layers[index].content,
                   button.action.rawValue == "state.run", let command = button.arg {
                    actionControl(index: index, command: command, variables: variables, ar: ar)
                }
            }
            Button(ar ? "إنهاء التجربة" : "End preview") {
                trial = WidgetStates()
                testingState = false
            }
        }
    }

    private func actionControl(index: Int, command: String, variables: [StateVariable], ar: Bool) -> some View {
        let spec = model.design.spec
        let condition = spec.layers[index].when
        var context = RenderContext(language: model.previewLanguage, fieldValues: model.design.fieldValues)
        context.overrides = trial.preview(variables, scope: "preview")
        let resolver = BindingResolver(spec: spec, context: context)
        let enabled = condition.map { SpecExpression($0) != nil && resolver.isSatisfied($0) } ?? true
        return DisclosureGroup((ar ? "زر " : "Button ") + String(index + 1) + " · " + command) {
            TextField(ar ? "الأمر" : "Action", text: Binding(get: { command }, set: { text in
                guard model.design.spec.layers.indices.contains(index),
                      case .button(var button) = model.design.spec.layers[index].content else { return }
                button.arg = text
                model.design.spec.layers[index].content = .button(button)
            })).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField(ar ? "شرط الظهور" : "Show when", text: Binding(get: { condition ?? "" }, set: { text in
                guard model.design.spec.layers.indices.contains(index) else { return }
                model.design.spec.layers[index].when = text.isEmpty ? nil : text
            })).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button(ar ? "جرّب الزر" : "Try button") {
                trial.run(StateTap(scope: "preview", variables: variables, run: command))
                testingState = true
            }.disabled(!enabled || StateProgram(command) == nil)
        }
    }

    /// Preview requests, this size's layout, delete.
    @ViewBuilder private var morePane: some View {
        PreviewRequestSection(model: model)
        if model.editingSize != model.primaryFamily {
            Section {
                Button("editor.size.remove", role: .destructive) { model.removeEditedSize() }
                    .accessibilityIdentifier("ax.editor.size.remove")
            } footer: {
                Text("editor.size.remove.footer")
            }
        }
        if !model.isNew {
            Section {
                Button("mywidgets.delete", role: .destructive) { confirmingDelete = true }
                    .accessibilityIdentifier("ax.editor.delete")
            }
        }
    }

    @ViewBuilder private var issuesSection: some View {
        if !model.issues.isEmpty {
            Section {
                ForEach(Array(model.issues.enumerated()), id: \.offset) { _, issue in
                    Label(issue.description, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("editor.issues")
            }
            .accessibilityIdentifier("ax.editor.issues")
        }
    }

    /// The live preview at real size on a soft stage, with the size switch and the preview language.
    private var stage: some View {
        @Bindable var model = model
        let canvas = model.design.spec.family.canvas
        return VStack(spacing: 12) {
            DesignPreview(design: model.design, image: model.newPhoto ?? designs.image(for: model.design),
                          language: model.previewLanguage,
                          overrides: testingState ? trial.preview(model.design.spec.state ?? [], scope: "preview") : [:])
                .frame(maxWidth: canvas.width, maxHeight: min(canvas.height, 220))
                .frame(maxWidth: .infinity)
                .id("\(model.previewLanguage).\(model.editingSize.rawValue)")
                .accessibilityLabel(Text("detail.preview.label \(model.design.name)"))
                .accessibilityHint(Text("editor.preview.footer"))
                .accessibilityIdentifier("ax.editor.preview")
            placePicker
            HStack(spacing: 10) {
                if model.isLockScreen {
                    Picker("editor.place.shape", selection: Binding(get: { model.design.spec.family }, set: { model.move(to: $0) })) {
                        Text("editor.place.circular").tag(SpecFamily.circular)
                        Text("editor.place.rectangular").tag(SpecFamily.rectangular)
                        Text("editor.place.inline").tag(SpecFamily.inline)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("ax.editor.place.shape")
                }
                if !model.editableSizes.isEmpty {
                    Picker("editor.size", selection: Binding(get: { model.editingSize }, set: { model.switchSize(to: $0) })) {
                        ForEach(model.editableSizes, id: \.self) { size in
                            Text(TemplateDetailView.sizeName(size)).tag(size)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("ax.editor.size")
                }
                Menu {
                    Picker("editor.previewLanguage", selection: $model.previewLanguage) {
                        Text(verbatim: "العربية").tag("ar")
                        Text(verbatim: "English").tag("en")
                    }
                } label: {
                    Image(systemName: "character.bubble")
                        .font(.body.weight(.medium))
                        .frame(width: 36, height: 32)
                        .background(Capsule().fill(Color(uiColor: .tertiarySystemFill)))
                }
                .accessibilityLabel(Text("editor.previewLanguage"))
                .accessibilityIdentifier("ax.editor.previewLanguage")
            }
            if !model.editableSizes.isEmpty, !model.hasLayout(model.editingSize) || model.editingSize != model.primaryFamily {
                Text("editor.size.footer")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else if model.isLockScreen {
                Text("editor.place.lock.footer")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.6))
    }
}

// MARK: Sections

extension EditorView {
    /// Home or Lock Screen (ADR-042): saving puts the design in that section of My widgets.
    private var placePicker: some View {
        Picker("editor.place", selection: Binding(get: { model.isLockScreen }, set: { model.move(to: $0 ? .rectangular : nil) })) {
            Text("editor.place.home").tag(false)
            Text("editor.place.lock").tag(true)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("ax.editor.place")
    }

    /// AI results: overlaps the model left that the app couldn't fix go to the layer editor.
    @ViewBuilder private var layoutSection: some View {
        switch layout {
        case .clean:
            EmptyView()
        case .fixed:
            Section {
                Label("editor.layout.fixed", systemImage: "wand.and.stars")
                    .font(.footnote)
            }
            .accessibilityIdentifier("ax.editor.layout.fixed")
        case .needsEditing:
            Section {
                Label("editor.layout.needsEditing", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                if !model.overlapping.isEmpty {
                    NavigationLink {
                        LayersView(model: model, parent: [])
                    } label: {
                        Label("editor.layout.openLayers", systemImage: "square.3.layers.3d")
                    }
                    .accessibilityIdentifier("ax.editor.layout.openLayers")
                } else {
                    Label("editor.layout.resolved", systemImage: "checkmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }
            .accessibilityIdentifier("ax.editor.layout.warning")
        }
    }

    private var layersSection: some View {
        Section {
            NavigationLink {
                LayersView(model: model, parent: [])
            } label: {
                LabeledContent {
                    if !model.overlapping.isEmpty {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    Text(verbatim: "\(model.design.spec.layers.count)")
                } label: {
                    Label("editor.layers", systemImage: "square.3.layers.3d")
                }
            }
            .accessibilityIdentifier("ax.editor.layers")
            NavigationLink {
                CanvasEditorView(model: model)
            } label: {
                Label("canvas.title", systemImage: "rectangle.and.hand.point.up.left")
            }
            .accessibilityIdentifier("ax.editor.canvas")
        } footer: {
            Text("editor.layers.entry.footer")
        }
    }

    private var photoSection: some View {
        @Bindable var model = model
        // Read before the picker's Sendable label closure.
        let title: LocalizedStringKey = model.design.imageFile == nil && model.newPhoto == nil ? "editor.photo.pick" : "editor.photo.change"
        return Section {
            PhotosPicker(selection: $model.photoItem, matching: .images) {
                Label(title, systemImage: "photo")
            }
            .accessibilityIdentifier("ax.editor.photo")
            if model.isProcessingPhoto {
                ProgressView()
            }
            if !model.stashed.isEmpty {
                // ADR-036: recent photos, one tap to reuse.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.stashed, id: \.self) { name in
                            Button { model.useStashed(name) } label: {
                                StashThumbnail(name: name)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("stash.use"))
                        }
                    }
                }
                .accessibilityIdentifier("ax.editor.stash")
            }
        } header: {
            Text("editor.photo")
        } footer: {
            if model.design.imageLayer?.layer.filter == .halftone {
                Text("editor.photo.halftone")
            } else {
                Text("editor.photo.footer")
            }
        }
    }

    private var appearanceSection: some View {
        @Bindable var model = model
        return Section("editor.appearance") {
            // The Lock Screen draws in white only (ADR-051): themes and colors belong to the home layouts.
            if !model.isLockScreen {
                Picker("editor.theme", selection: $model.themeChoice) {
                    Text("editor.theme.template").tag("template")
                    Text("detail.light").tag("light")
                    Text("detail.dark").tag("dark")
                }
                .accessibilityIdentifier("ax.editor.theme")
                PalettePicker(model: model)
            }
            Picker("editor.clock", selection: $model.clockChoice) {
                Text("editor.clock.default").tag("default")
                Text("settings.clock.device").tag(ClockFormat.device.rawValue)
                Text("settings.clock.h12").tag(ClockFormat.h12.rawValue)
                Text("settings.clock.h24").tag(ClockFormat.h24.rawValue)
            }
            .accessibilityIdentifier("ax.editor.clock")
            if !model.isLockScreen { homeColors }
        }
    }

    @ViewBuilder private var homeColors: some View {
        @Bindable var model = model
        Toggle("editor.glass", isOn: $model.glassBackground)
            .accessibilityIdentifier("ax.editor.glass")
        Button {
            showsWallpaper = true
        } label: {
            Label(model.hasWallpaperBackground ? "wallpaper.edit" : "wallpaper.title", systemImage: "rectangle.dashed")
        }
        .accessibilityIdentifier("ax.editor.wallpaper")
        colorRow("editor.color.accent", token: "accent")
        colorRow("editor.color.bg", token: "bg")
        colorRow("editor.color.fg", token: "fg")
        colorRow("editor.color.muted", token: "muted")
        // Around a circle or capsule card (ADR-024).
        if model.design.spec.background.outerColor == "@outer" {
            colorRow("editor.color.outer", token: "outer")
        }
    }

    private func colorRow(_ title: LocalizedStringKey, token: String) -> some View {
        HStack {
            ColorPicker(title, selection: model.color(token), supportsOpacity: false)
            if model.design.colors[token] != nil {
                Button {
                    model.resetColor(token)
                } label: {
                    Image(systemName: "arrow.uturn.backward.circle")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("editor.color.reset"))
            }
        }
        .accessibilityIdentifier("ax.editor.color.\(token)")
    }

    // MARK: Save

    private func share() {
        let photo = model.newPhoto.flatMap { image -> Data? in
            let isDotted = (model.design.imageLayer?.layer.filter ?? .none) != .none
            return isDotted ? UIImage(cgImage: image).pngData() : UIImage(cgImage: image).jpegData(compressionQuality: 0.85)
        }
        sharing = ShareDraft(design: model.designForSaving, photo: photo ?? designs.imageData(for: model.design))
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            await pro.ready()
            saveNow()
        }
    }

    /// Refused by Free: the paywall opens over the editor, the work stays, and after an upgrade the save goes on once.
    private func saveNow() {
        do {
            let saved = model.designForSaving
            try designs.save(saved, newPhoto: model.newPhoto, proTools: model.pendingTools)
            let spec = saved.spec
            let live = live
            dismiss()
            appState.showMyWidgets(containing: saved)
            // What this design needs, asked for right after saving (ADR-027).
            Task { await WidgetPermissions.request(for: [spec], live: live) }
        } catch {
            if let request = UpgradeRequest(error, resume: save) {
                upgrade = request
                return
            }
            saveError = error is AccessDenied ? String(localized: "pro.notice.offline") : error.localizedDescription
        }
    }
}

/// "Copy preview + fix request" (ADR-029): the design drawn by the real renderer with sample data, as a PNG on
/// the clipboard with a request to compare it with the original image, so another AI (ChatGPT, Claude, Gemini)
/// can see its JSON's result and fix it.
private struct PreviewRequestSection: View {
    let model: EditorModel
    @State private var copied = false

    var body: some View {
        Section {
            Button {
                copy()
            } label: {
                Label(copied ? LocalizedStringKey("editor.preview.copied") : "editor.preview.copy",
                      systemImage: copied ? "checkmark.circle.fill" : "photo.on.rectangle.angled")
            }
            .accessibilityIdentifier("ax.editor.preview.copy")
        } footer: {
            Text("editor.preview.footer")
        }
    }

    private func copy() {
        let design = model.design
        guard let image = SpecSnapshot.render(design.spec, colors: design.colors, language: "en", userImage: model.newPhoto),
              let png = UIImage(cgImage: image).pngData() else { return }
        let notes = DesignRules.check(design.spec).findings.map { $0.message.resolved(language: "en") }
            + model.issues.map(\.description)
        let text = ExternalAI.previewRequest(names: [design.name], notes: notes)
        UIPasteboard.general.setItems([[UTType.png.identifier: png, UTType.utf8PlainText.identifier: text]])
        copied = true
    }
}

/// A stashed photo as a small square (ADR-036).
private struct StashThumbnail: View {
    let name: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.secondary.opacity(0.2)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .task {
            if let data = SharedStore().stashedPhoto(name) { image = UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 112, height: 112)) }
        }
    }
}
