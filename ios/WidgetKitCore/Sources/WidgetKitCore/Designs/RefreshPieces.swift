import Foundation

/// What the user can put on a layout about its data (ADR-068): a refresh button, the time of the last update, and a sign that
/// shows while a value is old. They are ordinary layers: they move, take other colors, travel in files and are deleted like
/// any other, and no design gets one by itself. Twin of `RefreshPieces.kt`; both run `Fixtures/Refresh/pieces.json`.
public enum RefreshPiece: String, CaseIterable, Sendable, Identifiable {
    case button, updated, stale

    public var id: String { rawValue }

    /// Whether `layer` is one of this piece's layers.
    func matches(_ layer: Layer) -> Bool {
        switch self {
        case .button:
            if case .button(let button) = layer.content { return button.action.rawValue == "widget.refresh" }
            return false
        case .updated: return DataRequirements.bindingNames(in: layer).contains { $0.trimmingCharacters(in: .whitespaces) == "data.lastUpdated" }
        case .stale: return layer.when?.contains("data.isStale") == true
        }
    }

    public func isOn(_ spec: WidgetSpec) -> Bool { spec.layers.contains { $0.flattened.contains(where: matches) } }

    /// Room the piece takes, in canvas points.
    var size: (w: Double, h: Double) {
        switch self {
        case .button: (44, 44)
        case .updated: (110, 14)
        case .stale: (14, 14)
        }
    }

    /// The layout with the piece in the corner or at the edge that covers the least, in English and in Arabic; nil when a button
    /// is everywhere it could go: two small tap areas must never lie on each other.
    public func added(to spec: WidgetSpec) -> WidgetSpec? {
        guard !isOn(spec) else { return spec }
        guard !spec.family.isLockScreen else { return nil }
        let width = Double(spec.family.canvas.width), height = Double(spec.family.canvas.height)
        let inset = self == .button ? 2.0 : 12.0
        let right = width - size.w - inset, bottom = height - size.h - inset, middle = (width - size.w) / 2
        let places = self == .updated ? [(middle, bottom), (inset, bottom), (right, bottom), (middle, inset)]
            : [(right, inset), (inset, inset), (right, bottom), (inset, bottom)]
        let frames = places.map { Frame(x: $0.0, y: $0.1, w: size.w, h: size.h) }
        func covers(_ frame: Frame, _ layer: Layer) -> Double {
            // The piece changes sides in Arabic; a layer that doesn't can then be under it.
            max(Self.overlap(frame, layer.frame), layer.mirror == true ? 0 : Self.overlap(frame.mirrored(canvasWidth: width), layer.frame))
        }
        // A card or a photo behind everything is no obstacle.
        let inFront = spec.layers.filter { $0.frame.w * $0.frame.h <= width * height * 0.6 }
        func covered(_ frame: Frame) -> Double { inFront.reduce(0) { $0 + covers(frame, $1) } }
        // A tap on the whole widget stays under the small one.
        let buttons = inFront.filter { $0.flattened.contains { if case .button = $0.content { true } else { false } } || Self.hasRowTaps($0) }
        let free = frames.filter { frame in self != .button || buttons.allSatisfy { covers(frame, $0) == 0 } }
        guard let place = free.enumerated().min(by: { (covered($0.element), $0.offset) < (covered($1.element), $1.offset) })?.element else { return nil }
        var next = spec
        switch self {
        case .button:
            let icon = Frame(x: place.x + 13, y: place.y + 13, w: 18, h: 18)
            guard let action = ButtonLayer.Action.allCases.first(where: { $0.rawValue == "widget.refresh" }) else { return nil }
            next.layers.append(Layer(frame: icon, mirror: true, content: .icon(IconLayer(symbol: "arrow.clockwise", size: 15, color: "@muted"))))
            next.layers.append(Layer(frame: place, mirror: true, content: .button(ButtonLayer(action: action, label: .localized(en: "Refresh", ar: "تحديث")))))
        case .updated:
            let text = TextLayer(value: .localized(en: "Updated {{data.lastUpdated}}", ar: "آخر تحديث {{data.lastUpdated}}"),
                                 font: FontSpec(family: "system", size: 10), color: "@muted", align: .center, maxLines: 1)
            next.layers.append(Layer(frame: place, mirror: true, content: .text(text)))
        case .stale:
            next.layers.append(Layer(frame: place, mirror: true, when: "{{data.isStale}} == 1",
                                     content: .icon(IconLayer(symbol: "exclamationmark.triangle.fill", size: 11, color: "@accent"))))
        }
        return next
    }

    /// The layout without the piece; a refresh button takes the icon drawn for it along.
    public func removed(from spec: WidgetSpec) -> WidgetSpec {
        var next = spec
        let own = spec.layers.filter { $0.flattened.contains(where: matches) }
        next.layers.removeAll { layer in
            if layer.flattened.contains(where: matches) { return true }
            guard self == .button, case .icon(let icon) = layer.content, icon.symbol == "arrow.clockwise" else { return false }
            return own.contains { Self.overlap($0.frame, layer.frame) >= layer.frame.w * layer.frame.h * 0.9 }
        }
        return next
    }

    /// Lists with their own checkboxes take taps too.
    static func hasRowTaps(_ layer: Layer) -> Bool {
        if case .list = layer.content { return true }
        return false
    }

    static func overlap(_ a: Frame, _ b: Frame) -> Double {
        max(0, min(a.x + a.w, b.x + b.w) - max(a.x, b.x)) * max(0, min(a.y + a.h, b.y + b.h) - max(a.y, b.y))
    }
}
