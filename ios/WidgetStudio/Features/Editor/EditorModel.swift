import CoreGraphics
import Observation
import PhotosUI
import SwiftUI
import UIKit
import WidgetKitCore

/// The design being edited (M3): every field the template defines, theme and colors, and a
/// photo processed for the widget (downscaled; halftone/mono applied once, here, ADR-015).
@MainActor
@Observable
final class EditorModel {
    var design: SavedDesign {
        didSet { recordChange(from: oldValue) }
    }
    let isNew: Bool
    /// As it was opened: what Pro styles are compared with (ADR-048).
    @ObservationIgnored private let original: SavedDesign
    /// Pro tools used in this session, undone and redone with the design.
    private(set) var proTools: Set<ProTool> = []
    struct Step: Equatable {
        var design: SavedDesign
        var tools: Set<ProTool>
    }
    /// The processed photo picked in this session (stored on save).
    private(set) var newPhoto: CGImage?
    private(set) var isProcessingPhoto = false
    /// Set by the PhotosPicker; the view calls `loadPhoto` when it changes.
    var photoItem: PhotosPickerItem?
    var previewLanguage = RenderContext.preferredLanguage
    /// The States panel's preview: which state to show, and with what values (ADR-028).
    var previewForced: [String: String] = [:]
    var previewOverrides: [String: String] = [:]

    /// The size the design is saved with as its main layout (ADR-037).
    var primaryFamily: SpecFamily {
        design.spec.family.isLockScreen ? design.spec.family : homePrimary ?? design.spec.family
    }
    /// The main home size; nil until a Lock Screen design gets a home layout.
    @ObservationIgnored private var homePrimary: SpecFamily?

    /// `photo`: an already processed photo (the AI flow's "Build around my photo").
    init(design: SavedDesign, isNew: Bool, photo: CGImage? = nil) {
        self.design = design
        self.isNew = isNew
        original = design
        newPhoto = photo
        homePrimary = design.homeFamily
    }

    // MARK: Home or Lock Screen (ADR-042)

    var isLockScreen: Bool { design.spec.family.isLockScreen }

    /// Moves the design to a Lock Screen shape, or back to the home layout with `nil`. Each screen keeps its layout.
    func move(to family: SpecFamily?) {
        let moved = designForSaving.moved(to: family)
        guard moved != designForSaving else { return }
        commitStep()
        design = moved
        commitStep()
        if !isLockScreen, homePrimary == nil { homePrimary = design.spec.family }
        previewForced = [:]
        previewOverrides = [:]
    }

    /// What a tap on the whole widget does (ADR-043).
    func setTap(_ action: String?, value: String? = nil) {
        commitStep()
        WidgetTap.set(action, value: value, in: &design)
        commitStep()
    }

    // MARK: Variables (ADR-062)

    /// Taps on the preview change a copy that is thrown away, never the saved days.
    private(set) var isTrying = false
    private(set) var trial = WidgetStates()
    /// Days the trial is ahead of today.
    private(set) var trialDays = 0
    static let trialScope = "trial"

    func trialDate(from now: Date) -> Date { Calendar.current.date(byAdding: .day, value: trialDays, to: now) ?? now }

    func startTrial() {
        trial = WidgetStates()
        trialDays = 0
        isTrying = true
    }

    func endTrial() { isTrying = false }

    func tryNextDay() { trialDays += 1 }

    func tryTap(_ run: String) {
        trial.run(StateTap(scope: Self.trialScope, variables: design.spec.state ?? [], run: run), at: trialDate(from: .now))
    }

    func variableName(_ key: String) -> String {
        StateEditing.name(of: key, in: design, language: RenderContext.preferredLanguage)
    }

    /// The text field that names a variable, when the design has one.
    func nameField(of key: String) -> FieldSpec? {
        design.spec.field("\(key)Name").flatMap { $0.type == .text ? $0 : nil }
    }

    /// A button in the words it says, else its command.
    func tapTitle(_ index: Int) -> String {
        guard design.spec.layers.indices.contains(index), case .button(let button) = design.spec.layers[index].content else { return "" }
        let language = RenderContext.preferredLanguage
        let resolver = BindingResolver(spec: design.spec, context: RenderContext(language: language, fieldValues: design.fieldValues))
        return button.label.map { resolver.render($0.resolved(language: language)) } ?? button.arg ?? button.action.rawValue
    }

    func addVariable(_ kind: StateVariable.Kind) {
        commitStep()
        design.spec.state = (design.spec.state ?? []) + [StateEditing.make(kind, in: design.spec)]
        commitStep()
    }

    /// One more row like `key`; false when no size has room for it.
    func addVariable(like key: String, named name: String) -> Bool {
        guard let addition = StateEditing.adding(like: key, named: .plain(name), to: design.spec) else { return false }
        commitStep()
        design.spec = addition.spec
        commitStep()
        return true
    }

    func removeVariable(_ key: String) {
        commitStep()
        design = StateEditing.shelving(key, in: design)
        commitStep()
    }

    func restore(_ key: String) -> Bool {
        guard let restored = StateEditing.restoring(key, in: design) else { return false }
        commitStep()
        design = restored
        commitStep()
        return true
    }

    func swapVariables(_ first: String, _ second: String) {
        commitStep()
        design.spec = StateEditing.swapping(first, second, in: design.spec)
        commitStep()
    }

    /// Variables of the saved design whose days would no longer show after saving; asked about first.
    var lostHistory: [String] {
        isNew ? [] : StateVariable.lost(from: original.spec.state ?? [], to: design.spec.state ?? [])
    }

    /// Their names as the user knew them.
    var lostNames: [String] {
        lostHistory.map { StateEditing.name(of: $0, in: original, language: RenderContext.preferredLanguage) }
    }

    /// A change by words, accepted: one step to undo.
    func apply(_ revision: DesignRevision) {
        commitStep()
        endTrial()
        design = revision.design
        commitStep()
    }

    // MARK: Logos (ADR-042)

    /// The user's picture for an `app` field, or nil to remove it.
    func setLogo(_ data: Data?, for field: FieldSpec) {
        var logos = design.logos ?? [:]
        logos[field.key] = data.flatMap(SavedDesign.logoData)
        commitStep()
        design.logos = logos.isEmpty ? nil : logos
        commitStep()
    }

    /// The user's own picture in place of a fixed icon (ADR-049): an `app` field holds it, like a logo, so sharing,
    /// backups and the widget treat it the same way.
    func setIconPicture(_ data: Data, at path: LayerEditing.Path) {
        guard let picture = SavedDesign.logoData(from: data), var layer = LayerEditing.layer(at: path, in: design.spec.layers),
              case .icon(let icon) = layer.content else { return }
        var number = 1
        while design.spec.field("icon\(number)") != nil { number += 1 }
        let key = "icon\(number)"
        // An icon in a stack has no frame of its own; a picture needs one.
        if layer.frame.w <= 0 { layer.frame.w = icon.size }
        if layer.frame.h <= 0 { layer.frame.h = icon.size }
        layer.content = .image(ImageLayer(source: "{{app.\(key).icon}}", fit: .fit))
        var next = design
        next.spec.fields.append(FieldSpec(key: key, type: .app, label: .localized(en: "Icon picture \(number)", ar: "صورة الأيقونة \(number)")))
        LayerEditing.replace(at: path, in: &next.spec.layers, with: layer)
        next.logos = (next.logos ?? [:]).merging([key: picture]) { _, new in new }
        commitStep()
        design = next
        commitStep()
    }

    // MARK: Sizes (ADR-037)

    /// The size being edited: always the spec's main layout while editing.
    var editingSize: SpecFamily { design.spec.family }

    /// Sizes the editor offers: the home sizes (not for Lock Screen designs).
    var editableSizes: [SpecFamily] {
        design.spec.family.isLockScreen ? [] : [.small, .medium, .large]
    }

    func hasLayout(_ size: SpecFamily) -> Bool { design.spec.hasLayout(for: size) }

    /// Edits another size: its layout becomes the main one (a new size starts as a scaled copy).
    func switchSize(to size: SpecFamily) {
        guard size != editingSize else { return }
        commitStep()
        design.spec = design.spec.promoting(size)
        commitStep()
    }

    /// Removes the edited size's own layout and goes back to the main size.
    func removeEditedSize() {
        guard editingSize != primaryFamily else { return }
        let removed = editingSize
        commitStep()
        design.spec = design.spec.promoting(primaryFamily)
        design.spec.removeLayout(for: removed)
        commitStep()
    }

    /// The design as saved: the main size back in front.
    var designForSaving: SavedDesign {
        var saved = design
        saved.spec = saved.spec.promoting(primaryFamily)
        return saved
    }

    // MARK: Undo (ADR-032)

    private(set) var history = EditHistory<Step>()
    @ObservationIgnored private var lastChange = Date.distantPast
    @ObservationIgnored private var isRestoring = false
    /// A frame copied on the canvas, pasted on another layer.
    var copiedFrame: Frame?

    /// Changes less than a second apart (a slider, a drag) are one step.
    private func recordChange(from old: SavedDesign) {
        guard !isRestoring, old != design else { return }
        if Date.now.timeIntervalSince(lastChange) > 0.8 { history.record(Step(design: old, tools: proTools)) }
        lastChange = .now
    }

    func undo() {
        guard let previous = history.undo(from: Step(design: design, tools: proTools)) else { return }
        restore(previous)
    }

    func redo() {
        guard let next = history.redo(from: Step(design: design, tools: proTools)) else { return }
        restore(next)
    }

    private func restore(_ value: Step) {
        isRestoring = true
        design = value.design
        proTools = value.tools
        isRestoring = false
        lastChange = .distantPast
    }

    /// Ends the current step, so the next change can be undone on its own.
    func commitStep() {
        lastChange = .distantPast
    }

    // MARK: Pro styles (ADR-048)

    /// Pro styles that saving would keep; empty once they are undone or replaced.
    var pendingTools: Set<ProTool> { ProStyle.pending(proTools, from: original, to: designForSaving) }

    func apply(_ tool: ProTool, _ change: (SavedDesign) -> SavedDesign) {
        commitStep()
        design = change(design)
        proTools.insert(tool)
        commitStep()
    }

    func removeProStyles() {
        commitStep()
        design = ProStyle.removing(pendingTools, from: design, original: original)
        commitStep()
    }

    var issues: [SpecIssue] { DesignEditing.validate(design) }
    var canSave: Bool { issues.isEmpty && !isProcessingPhoto }

    /// Fields edited in their own sections (photos have the photo section).
    /// A Lock Screen layout keeps every home field but lists only those it shows.
    var editableFields: [FieldSpec] {
        let tapKey = isLockScreen ? WidgetTap.field(in: design.spec)?.key : nil
        return design.spec.fields.filter { $0.type != .image && $0.key != tapKey && !WidgetTap.isTapField($0.key) && (!isLockScreen || LockScreenLayout.uses($0.key, in: design.spec)) }
    }
    var hasPhoto: Bool { design.imageLayer != nil }

    // MARK: Field bindings

    /// One language of a bilingual field (text, city).
    func text(_ field: FieldSpec, language: String) -> Binding<String> {
        Binding(
            get: { DesignEditing.value(of: field.key, in: self.design)?.resolved(language: language) ?? "" },
            set: { newValue in
                let current = DesignEditing.value(of: field.key, in: self.design)
                var en = current?.resolved(language: "en") ?? ""
                var ar = current?.resolved(language: "ar") ?? ""
                if language == "ar" { ar = newValue } else { en = newValue }
                self.design.fieldValues[field.key] = .localized(en: en, ar: ar)
            }
        )
    }

    /// A single-value field (number, shortcut, url, timezone, icon, color).
    func plain(_ field: FieldSpec) -> Binding<String> {
        Binding(
            get: { DesignEditing.value(of: field.key, in: self.design)?.resolved(language: "en") ?? "" },
            set: { self.design.fieldValues[field.key] = .plain($0) }
        )
    }

    func date(_ field: FieldSpec) -> Binding<Date> {
        Binding(
            get: { self.plain(field).wrappedValue.isEmpty ? .now : FieldValues.date(self.plain(field).wrappedValue) ?? .now },
            set: { self.design.fieldValues[field.key] = .plain(DesignEditing.dateValue($0, for: field)) }
        )
    }

    func dateHasTime(_ field: FieldSpec) -> Bool {
        field.default?.allValues.first?.contains("T") ?? false
    }

    // MARK: Appearance

    /// "template" | "light" | "dark" for the picker.
    var themeChoice: String {
        get { design.theme?.rawValue ?? "template" }
        set { design.theme = SpecTheme(rawValue: newValue) }
    }

    /// "default" (the Settings clock) or a `ClockFormat` for this design (ADR-017).
    var clockChoice: String {
        get { design.clockFormat?.rawValue ?? "default" }
        set { design.clockFormat = ClockFormat(rawValue: newValue) }
    }

    /// How often its widgets ask for new data (ADR-068); smart is what a design without a choice does.
    var refreshMode: RefreshMode {
        get { design.refresh ?? .smart }
        set { design.refresh = newValue == .smart ? nil : newValue }
    }

    /// Puts a refresh piece on the edited size, or takes it off; false when there is no free place for the button.
    func set(_ piece: RefreshPiece, on: Bool) -> Bool {
        guard let next = on ? piece.added(to: design.spec) : piece.removed(from: design.spec) else { return false }
        commitStep()
        design.spec = next
        commitStep()
        return true
    }

    /// A color override, shown with the theme's value when not overridden.
    func color(_ token: String) -> Binding<Color> {
        Binding(
            get: {
                let hex = self.design.colors[token] ?? SpecTokens.hex(token, theme: self.design.effectiveTheme) ?? "#000000"
                return Color(hex: hex)
            },
            set: { self.design.colors[token] = Self.hex($0) }
        )
    }

    func resetColor(_ token: String) {
        design.colors[token] = nil
    }

    /// The frosted glass background (ADR-023); turning it off restores the one it replaced.
    var glassBackground: Bool {
        get { design.spec.background.type == .glass }
        set {
            let current = design.spec.background
            if newValue, current.type != .glass {
                replacedBackground = current
                design.spec.background = Background(type: .glass, outerColor: current.outerColor)
            } else if !newValue, current.type == .glass {
                design.spec.background = replacedBackground ?? Background(type: .solid, color: "@bg", outerColor: current.outerColor)
            }
        }
    }
    private var replacedBackground: Background?

    static func hex(_ color: Color) -> String {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    // MARK: Layers (M6.1, ADR-022)

    /// Top-level layers whose text (or an icon over text) covers another.
    var overlapping: Set<Int> { SpecLayout.overlapping(in: design.spec.layers) }

    /// The layers inside `parent` (`[]` = the top level).
    func layers(in parent: LayerEditing.Path) -> [Layer] {
        guard !parent.isEmpty else { return design.spec.layers }
        guard case .stack(let stack)? = LayerEditing.layer(at: parent, in: design.spec.layers)?.content else { return [] }
        return stack.children
    }

    /// The layer at `path`; nil once it's gone (deleted, or its stack was ungrouped).
    func layer(_ path: LayerEditing.Path) -> Binding<Layer>? {
        guard let current = LayerEditing.layer(at: path, in: design.spec.layers) else { return nil }
        return Binding(
            get: { LayerEditing.layer(at: path, in: self.design.spec.layers) ?? current },
            set: { LayerEditing.replace(at: path, in: &self.design.spec.layers, with: $0) }
        )
    }

    func removeLayer(_ path: LayerEditing.Path) {
        LayerEditing.remove(at: path, in: &design.spec.layers)
    }

    func duplicateLayer(_ path: LayerEditing.Path) {
        LayerEditing.duplicate(at: path, in: &design.spec.layers)
    }

    func moveLayers(in parent: LayerEditing.Path, from source: IndexSet, to destination: Int) {
        LayerEditing.move(in: parent, from: source, to: destination, layers: &design.spec.layers)
    }

    /// Puts top-level layers in one stack; false when they can't share one.
    func groupLayers(_ indexes: Set<Int>) -> Bool {
        LayerEditing.group(Array(indexes), in: &design.spec.layers) != nil
    }

    func ungroupLayer(_ index: Int) {
        LayerEditing.ungroup(at: index, in: &design.spec.layers)
    }

    /// The same local fix the AI flow uses, on demand.
    func arrangeOverlaps() {
        design.spec = AILayoutFix.fix(design.spec)
    }

    // MARK: Transparent background (ADR-033)

    var hasWallpaperBackground: Bool {
        guard let first = design.spec.layers.first, case .image(let image) = first.content else { return false }
        return image.source == "user_image" && WallpaperCrop.isBackground(first, spec: design.spec)
    }

    /// Adds the bottom photo layer (once) and uses `photo` for it; false when the design shows a photo of its own.
    func useWallpaperBackground(_ photo: CGImage) -> Bool {
        guard let updated = WallpaperCrop.addingBackgroundLayer(to: design) else { return false }
        commitStep()
        design = updated
        newPhoto = photo
        return true
    }

    func removeWallpaperBackground() {
        guard hasWallpaperBackground else { return }
        commitStep()
        design.spec.layers.removeFirst()
        newPhoto = nil
        design.imageFile = nil
    }

    // MARK: Photo

    /// Loads the picked photo, applies its orientation, and processes it for the image layer.
    func loadPhoto(_ item: PhotosPickerItem) async {
        guard let slot = design.imageLayer else { return }
        isProcessingPhoto = true
        defer { isProcessingPhoto = false }
        guard let data = try? await item.loadTransferable(type: Data.self), let picked = UIImage(data: data),
              let upright = Self.upright(picked, maxSide: 2048) else { return }
        newPhoto = ImageProcessing.prepare(upright, frame: slot.frame, layer: slot.layer)
        // ADR-036: keep a smaller copy for other designs.
        if let small = Self.upright(picked, maxSide: 1024), let jpeg = UIImage(cgImage: small).jpegData(compressionQuality: 0.8) {
            try? SharedStore().stash(jpeg)
            stashed = SharedStore().stashedPhotos()
        }
    }

    /// Recently picked photos (ADR-036), newest first.
    var stashed: [String] = SharedStore().stashedPhotos()

    func useStashed(_ name: String) {
        guard let slot = design.imageLayer, let data = SharedStore().stashedPhoto(name), let picked = UIImage(data: data),
              let upright = Self.upright(picked, maxSide: 2048) else { return }
        newPhoto = ImageProcessing.prepare(upright, frame: slot.frame, layer: slot.layer)
    }

    /// Redraws with the photo's orientation applied, at most `maxSide` px, so CGImage is upright.
    static func upright(_ image: UIImage, maxSide: CGFloat) -> CGImage? {
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }
}
