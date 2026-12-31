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

    /// What is drawn of it: the button's icon stands in the middle of its tap area.
    private func ink(of place: Frame) -> Frame {
        self == .button ? Frame(x: place.x + 13, y: place.y + 13, w: 18, h: 18) : place
    }

    /// The layout with the piece where it covers the least, in English and in Arabic, and closest to its usual place: the top
    /// corner, or the middle of the bottom edge for the time. nil when a button has no free place: two small tap areas must
    /// never lie on each other.
    public func added(to spec: WidgetSpec) -> WidgetSpec? {
        guard !isOn(spec) else { return spec }
        guard !spec.family.isLockScreen else { return nil }
        let width = Double(spec.family.canvas.width), height = Double(spec.family.canvas.height)
        let inset = self == .button ? 2.0 : 12.0
        let right = width - size.w - inset, bottom = height - size.h - inset
        let usual = self == .updated ? (x: (width - size.w) / 2, y: bottom) : (x: right, y: inset)
        func covers(_ frame: Frame, _ layer: Layer) -> Double {
            // The piece changes sides in Arabic; a layer that doesn't can then be under it.
            max(Self.overlap(frame, layer.frame), layer.mirror == true ? 0 : Self.overlap(frame.mirrored(canvasWidth: width), layer.frame))
        }
        // A card or a photo behind everything is no obstacle, and a tap on the whole widget stays under the small one.
        let inFront = spec.layers.filter { $0.frame.w * $0.frame.h <= width * height * 0.6 }
        let buttons = inFront.filter { $0.flattened.contains { if case .button = $0.content { true } else { false } } || Self.hasRowTaps($0) }
        let drawn = inFront.filter { if case .button = $0.content { false } else { true } }
        func covered(_ frame: Frame) -> Double {
            // Standing on a panel is less bad than standing on a text.
            drawn.reduce(0) { sum, layer in
                if case .shape = layer.content { sum + covers(ink(of: frame), layer) / 4 } else { sum + covers(ink(of: frame), layer) }
            }
        }
        let isRound = spec.card?.shape == .circle || (spec.background.outerColor != nil && spec.background.cardShape != .capsule)
        func isInside(_ frame: Frame) -> Bool {
            guard isRound else { return true }
            let mark = ink(of: frame), radius: Double = min(width, height) / 2 - 6
            let corners: [(Double, Double)] = [(mark.x, mark.y), (mark.x + mark.w, mark.y), (mark.x, mark.y + mark.h), (mark.x + mark.w, mark.y + mark.h)]
            return corners.allSatisfy { corner in
                let across: Double = corner.0 - width / 2, down: Double = corner.1 - height / 2
                return across * across + down * down <= radius * radius
            }
        }
        var best: (frame: Frame, covered: Double, away: Double)?
        for y in Array(stride(from: inset, to: bottom, by: 4)) + [bottom] {
            for x in Array(stride(from: inset, to: right, by: 4)) + [right, usual.x] {
                let frame = Frame(x: x, y: y, w: size.w, h: size.h)
                guard isInside(frame), self != .button || buttons.allSatisfy({ covers(frame, $0) == 0 }) else { continue }
                let on = covered(frame), away = (x - usual.x) * (x - usual.x) + (y - usual.y) * (y - usual.y)
                if let now = best, (now.covered, now.away) <= (on, away) { continue }
                best = (frame, on, away)
            }
        }
        guard let place = best?.frame else { return nil }
        // The color of the design's own texts can be read on it.
        let color = spec.layers.lazy.flatMap(\.flattened).compactMap { if case .text(let text) = $0.content { text.color } else { nil } }.first ?? "@fg"
        var next = spec
        switch self {
        case .button:
            guard let action = ButtonLayer.Action.allCases.first(where: { $0.rawValue == "widget.refresh" }) else { return nil }
            next.layers.append(Layer(frame: ink(of: place), opacity: 0.8, mirror: true, content: .icon(IconLayer(symbol: "arrow.clockwise", size: 15, color: color))))
            next.layers.append(Layer(frame: place, mirror: true, content: .button(ButtonLayer(action: action, label: .localized(en: "Refresh", ar: "تحديث")))))
        case .updated:
            let text = TextLayer(value: .localized(en: "Updated {{data.lastUpdated}}", ar: "آخر تحديث {{data.lastUpdated}}"),
                                 font: FontSpec(family: "system", size: 10), color: color, align: .center, maxLines: 1)
            next.layers.append(Layer(frame: place, opacity: 0.8, mirror: true, content: .text(text)))
        case .stale:
            next.layers.append(Layer(frame: place, mirror: true, when: "{{data.isStale}} == 1",
                                     content: .icon(IconLayer(symbol: "exclamationmark.triangle.fill", size: 11, color: color))))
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
