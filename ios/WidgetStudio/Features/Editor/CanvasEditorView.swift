import SwiftUI
import WidgetKitCore

/// ADR-032: the design on a canvas. Tap a layer to select it (several with Select several),
/// drag to move it with snapping guides, drag the corner to resize; align, distribute, nudge,
/// copy and paste a frame, set effects, undo and redo. Only top-level layers move here; a
/// stack's items follow their stack.
struct CanvasEditorView: View {
    @Environment(DesignsModel.self) private var designs
    @Bindable var model: EditorModel
    @State private var selection: [Int] = []
    @State private var lockAspect = false
    @State private var multiple = false
    @State private var dragStart: Frame?
    @State private var guidesX: [Double] = []
    @State private var guidesY: [Double] = []

    private var spec: WidgetSpec { model.design.spec }
    private var canvas: CGSize { spec.canvas }
    private var arabic: Bool { model.previewLanguage == "ar" }

    var body: some View {
        Form {
            Section {
                canvasView
                    .listRowBackground(Color.clear)
            } footer: {
                Text("canvas.footer")
            }
            Section {
                Toggle(arabic ? "حفظ النسب عند سحب الزوايا" : "Lock aspect ratio on corners", isOn: $lockAspect)
                Toggle("canvas.multiple", isOn: $multiple)
                    .onChange(of: multiple) { _, on in if !on, let last = selection.last { selection = [last] } }
                    .accessibilityIdentifier("ax.canvas.multiple")
            }
            if !selection.isEmpty { arrangeSection }
            if selection.count == 1, let index = selection.first, spec.layers.indices.contains(index) {
                EffectsSection(model: model, index: index)
            }
        }
        .navigationTitle("canvas.title")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.undo(); clampSelection() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!model.history.canUndo)
                    .accessibilityLabel(Text("canvas.undo"))
                    .accessibilityIdentifier("ax.canvas.undo")
                Button { model.redo(); clampSelection() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!model.history.canRedo)
                    .accessibilityLabel(Text("canvas.redo"))
                    .accessibilityIdentifier("ax.canvas.redo")
            }
        }
    }

    // MARK: Canvas

    private var canvasView: some View {
        let family = spec.family.canvas
        return GeometryReader { proxy in
            let scale = min(proxy.size.width / family.width, proxy.size.height / family.height)
            ZStack(alignment: .topLeading) {
                DesignPreview(design: model.design, image: model.newPhoto ?? designs.image(for: model.design), language: model.previewLanguage)
                    .frame(width: family.width * scale, height: family.height * scale)
                    .allowsHitTesting(false)
                Color.clear.contentShape(Rectangle()).onTapGesture { selection.removeAll() }
                ForEach(Array(spec.layers.enumerated()), id: \.offset) { index, layer in
                    layerBox(index, layer: layer, scale: scale)
                }
                if selection.count == 1, let index = selection.first, spec.layers.indices.contains(index) {
                    ForEach(0..<9, id: \.self) { handle in
                        resizeHandle(index, x: handle % 3 - 1, y: handle / 3 - 1, scale: scale)
                    }
                }
                guides(scale: scale)
            }
            .frame(width: family.width * scale, height: family.height * scale)
            .frame(maxWidth: .infinity)
        }
        .aspectRatio(family.width / family.height, contentMode: .fit)
        .frame(maxWidth: family.width * 1.2)
        .frame(maxWidth: .infinity)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityIdentifier("ax.canvas.view")
    }

    // Small typed pieces: Intel Macs give up on type-checking the canvas as one expression.

    /// A layer's place on the screen, in points.
    private func screenRect(_ layer: Layer, scale: CGFloat) -> CGRect {
        let frame = shown(layer)
        let card = spec.cardFrame
        let left: Double = card.x + frame.x
        let top: Double = card.y + frame.y
        return CGRect(x: CGFloat(left) * scale, y: CGFloat(top) * scale, width: CGFloat(frame.w) * scale, height: CGFloat(frame.h) * scale)
    }

    private func layerBox(_ index: Int, layer: Layer, scale: CGFloat) -> some View {
        let rect = screenRect(layer, scale: scale)
        let selected: Bool = selection.contains(index)
        let border: Color = selected ? Color.accentColor : Color.secondary.opacity(0.35)
        let line = StrokeStyle(lineWidth: selected ? 2 : 1, dash: selected ? [] : [3, 3])
        let traits: AccessibilityTraits = selected ? [.isButton, .isSelected] : .isButton
        return Rectangle()
            .fill(Color.accentColor.opacity(selected ? 0.12 : 0.001))
            .overlay(Rectangle().stroke(border, style: line))
            .frame(width: max(rect.width, 8), height: max(rect.height, 8))
            .position(x: rect.midX, y: rect.midY)
            .onTapGesture { select(index) }
            .zIndex(selected ? 1 : 0)
            .highPriorityGesture(moveGesture(index, scale: scale))
            .accessibilityElement()
            .accessibilityLabel(Text(LayerRow.kind(layer.content)))
            .accessibilityAddTraits(traits)
    }

    /// One of the eight handles around the selected layer; `x` and `y` are -1, 0 or 1.
    @ViewBuilder private func resizeHandle(_ index: Int, x: Int, y: Int, scale: CGFloat) -> some View {
        let rect = screenRect(spec.layers[index], scale: scale)
        let isCenter: Bool = x == 0 && y == 0
        let fits: Bool = (x != 0 || rect.width > 52) && (y != 0 || rect.height > 52)
        if !isCenter && fits {
            Circle()
                .fill(Color.accentColor)
                .frame(width: 13, height: 13)
                .overlay(Circle().stroke(.white, lineWidth: 1.5))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
                .highPriorityGesture(resizeGesture(index, scale: scale, x: x, y: y))
                .position(x: rect.minX + rect.width * CGFloat(x + 1) / 2, y: rect.minY + rect.height * CGFloat(y + 1) / 2)
                .zIndex(2)
                .accessibilityLabel(Text("canvas.resize"))
        }
    }

    @ViewBuilder private func guides(scale: CGFloat) -> some View {
        let width: CGFloat = spec.family.canvas.width * scale
        let height: CGFloat = spec.family.canvas.height * scale
        let card = spec.cardFrame
        ForEach(guidesX, id: \.self) { x in
            Rectangle().fill(Color.pink).frame(width: 1, height: height)
                .position(x: CGFloat(card.x + x) * scale, y: height / 2)
        }
        ForEach(guidesY, id: \.self) { y in
            Rectangle().fill(Color.pink).frame(width: width, height: 1)
                .position(x: width / 2, y: CGFloat(card.y + y) * scale)
        }
    }

    /// The frame as drawn: mirrored layers sit at their mirrored frame in Arabic.
    private func shown(_ layer: Layer) -> Frame {
        arabic && layer.mirror == true ? layer.frame.mirrored(canvasWidth: canvas.width) : layer.frame
    }

    private func select(_ index: Int) {
        if multiple {
            if let at = selection.firstIndex(of: index) { selection.remove(at: at) } else { selection.append(index) }
        } else {
            selection = selection == [index] ? [] : [index]
        }
    }

    private func clampSelection() {
        selection = selection.filter { spec.layers.indices.contains($0) }
    }

    private func moveGesture(_ index: Int, scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                guard scale.isFinite, scale > 0, spec.layers.indices.contains(index) else { return }
                if dragStart == nil {
                    dragStart = spec.layers[index].frame
                    if !selection.contains(index) { selection = [index] }
                    model.commitStep()
                }
                guard let start = dragStart else { return }
                let mirrored = arabic && spec.layers[index].mirror == true
                let visible = mirrored ? start.mirrored(canvasWidth: canvas.width) : start
                let moved = CanvasArrange.moved(visible, dx: value.translation.width / scale, dy: value.translation.height / scale, canvas: canvas)
                let others = spec.layers.enumerated().filter { $0.offset != index }.map { shown($0.element) }
                let snap = CanvasArrange.snap(moved, others: others, canvas: canvas, threshold: 4 / scale)
                model.design.spec.layers[index].frame = mirrored ? snap.frame.mirrored(canvasWidth: canvas.width) : snap.frame
                guidesX = snap.guidesX
                guidesY = snap.guidesY
            }
            .onEnded { _ in
                dragStart = nil
                guidesX = []
                guidesY = []
                model.commitStep()
            }
    }

    private func resizeGesture(_ index: Int, scale: CGFloat, x: Int, y: Int) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                guard scale.isFinite, scale > 0, spec.layers.indices.contains(index) else { return }
                if dragStart == nil {
                    dragStart = spec.layers[index].frame
                    model.commitStep()
                }
                guard let start = dragStart else { return }
                let mirrored = arabic && spec.layers[index].mirror == true
                let visible = mirrored ? start.mirrored(canvasWidth: canvas.width) : start
                let frame = CanvasArrange.resize(visible, x: x, y: y, dx: value.translation.width / scale,
                                                 dy: value.translation.height / scale, canvas: canvas, lockAspect: lockAspect)
                model.design.spec.layers[index].frame = mirrored ? frame.mirrored(canvasWidth: canvas.width) : frame
            }
            .onEnded { _ in
                dragStart = nil
                model.commitStep()
            }
    }

    // MARK: Arrange

    private var arrangeSection: some View {
        Section {
            HStack {
                alignButton(.left, "align.horizontal.left")
                alignButton(.centerX, "align.horizontal.center")
                alignButton(.right, "align.horizontal.right")
                alignButton(.top, "align.vertical.top")
                alignButton(.centerY, "align.vertical.center")
                alignButton(.bottom, "align.vertical.bottom")
            }
            .buttonStyle(.borderless)
            if selection.count >= 3 {
                HStack {
                    Button("canvas.distribute.horizontal", systemImage: "distribute.horizontal.center") {
                        arrange { CanvasArrange.distribute(selection, axis: .horizontal, in: &$0) }
                    }
                    Spacer()
                    Button("canvas.distribute.vertical", systemImage: "distribute.vertical.center") {
                        arrange { CanvasArrange.distribute(selection, axis: .vertical, in: &$0) }
                    }
                }
                .buttonStyle(.borderless)
            }
            HStack {
                nudge("arrow.left", dx: -1, dy: 0)
                nudge("arrow.right", dx: 1, dy: 0)
                nudge("arrow.up", dx: 0, dy: -1)
                nudge("arrow.down", dx: 0, dy: 1)
            }
            .buttonStyle(.borderless)
            if selection.count == 1, let index = selection.first, spec.layers.indices.contains(index) {
                HStack {
                    Button("canvas.copyFrame", systemImage: "doc.on.doc") { model.copiedFrame = spec.layers[index].frame }
                        .accessibilityIdentifier("ax.canvas.copyFrame")
                    Spacer()
                    Button("canvas.pasteFrame", systemImage: "doc.on.clipboard") {
                        if let frame = model.copiedFrame {
                            arrange { $0[index].frame = CanvasArrange.clamped(frame, canvas: canvas) }
                        }
                    }
                    .disabled(model.copiedFrame == nil)
                    .accessibilityIdentifier("ax.canvas.pasteFrame")
                }
                .buttonStyle(.borderless)
                LabeledContent("canvas.frame") {
                    let frame = spec.layers[index].frame
                    Text(verbatim: "x \(Self.number(frame.x))  y \(Self.number(frame.y))  w \(Self.number(frame.w))  h \(Self.number(frame.h))")
                        .font(.caption.monospacedDigit())
                }
            }
        } header: {
            Text("canvas.arrange")
        } footer: {
            Text(selection.count == 1 ? "canvas.align.canvas" : "canvas.align.selection")
        }
    }

    private func alignButton(_ edge: CanvasArrange.Edge, _ symbol: String) -> some View {
        Button {
            arrange { CanvasArrange.align(selection, to: edge, in: &$0, canvas: canvas) }
        } label: {
            Image(systemName: symbol).frame(maxWidth: .infinity, minHeight: 36)
        }
        .accessibilityLabel(Text(LocalizedStringKey(key: "canvas.align.\(edge.rawValue)")))
        .accessibilityIdentifier("ax.canvas.align.\(edge.rawValue)")
    }

    private func nudge(_ symbol: String, dx: Double, dy: Double) -> some View {
        Button {
            arrange { layers in
                for index in selection where layers.indices.contains(index) {
                    let mirrored = arabic && layers[index].mirror == true
                    layers[index].frame = CanvasArrange.moved(layers[index].frame, dx: mirrored ? -dx : dx, dy: dy, canvas: canvas)
                }
            }
        } label: {
            Image(systemName: symbol).frame(maxWidth: .infinity, minHeight: 36)
        }
        .accessibilityLabel(Text(LocalizedStringKey(key: "canvas.nudge.\(symbol)")))
    }

    /// One undo step per button.
    private func arrange(_ change: (inout [Layer]) -> Void) {
        model.commitStep()
        var layers = spec.layers
        change(&layers)
        model.design.spec.layers = layers
        model.commitStep()
    }

    static func number(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}

/// ADR-032: a layer's shadow, blur and blend mode.
struct EffectsSection: View {
    @Bindable var model: EditorModel
    let index: Int

    private var layer: Layer { model.design.spec.layers[index] }

    var body: some View {
        Section("canvas.effects") {
            Toggle("canvas.shadow", isOn: Binding(
                get: { layer.shadow != nil },
                set: { on in edit { $0.shadow = on ? LayerShadow(color: "#00000066", radius: 6, x: 0, y: 3) : nil } }
            ))
            .accessibilityIdentifier("ax.canvas.shadow")
            if let shadow = layer.shadow {
                slider("canvas.shadow.radius", value: shadow.radius, range: 0...40) { value in edit { $0.shadow?.radius = value } }
                slider("canvas.shadow.y", value: shadow.y ?? 0, range: -20...20) { value in edit { $0.shadow?.y = value } }
                ColorPicker("canvas.shadow.color", selection: Binding(
                    get: { Color(hex: shadow.color) },
                    set: { color in edit { $0.shadow?.color = EditorModel.hex(color) + "99" } }
                ), supportsOpacity: false)
            }
            slider("canvas.blur", value: layer.blur ?? 0, range: 0...30) { value in edit { $0.blur = value > 0 ? value : nil } }
            Picker("canvas.blend", selection: Binding(
                get: { layer.blend ?? .normal },
                set: { value in edit { $0.blend = value == .normal ? nil : value } }
            )) {
                ForEach(BlendName.allCases, id: \.self) { name in
                    Text(LocalizedStringKey(key: "canvas.blend.\(name.rawValue)")).tag(name)
                }
            }
            .accessibilityIdentifier("ax.canvas.blend")
        }
    }

    private func slider(_ title: LocalizedStringKey, value: Double, range: ClosedRange<Double>, set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading) {
            LabeledContent(title, value: CanvasEditorView.number(value))
            Slider(value: Binding(get: { value }, set: { set(($0 * 2).rounded() / 2) }), in: range)
        }
    }

    private func edit(_ change: (inout Layer) -> Void) {
        guard model.design.spec.layers.indices.contains(index) else { return }
        change(&model.design.spec.layers[index])
    }
}
