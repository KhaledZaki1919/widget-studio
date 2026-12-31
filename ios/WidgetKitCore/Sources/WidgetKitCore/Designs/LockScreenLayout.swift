import Foundation

/// Turns a design into a Lock Screen widget (ADR-042). A Lock Screen widget is a fifth of the size and has
/// one tint, so the home layout is not shrunk: its content is laid out again. What the design is about
/// comes first (live values, then the largest text), with its level as a ring or a bar, one icon, and its
/// media or toggle buttons. Every value keeps its binding, so the rules of ADR-028 still hold.
public enum LockScreenLayout {
    /// The system tints by brightness, so a design's own dark text color would disappear: always white.
    static let ink = "#FFFFFF"
    private static let quiet = "#FFFFFFB3"
    private static let faint = "#FFFFFF40"

    /// `spec` laid out for a Lock Screen `family`. Fields are kept, so the user's values still apply.
    public static func make(from spec: WidgetSpec, family: SpecFamily) -> WidgetSpec {
        guard family.isLockScreen else { return spec }
        let parts = Parts(spec.layout(for: spec.family))
        let full = assemble(parts, spec: spec, family: family)
        guard !DesignRules.check(full).findings.isEmpty else { return full }
        // A fixed icon that meant something in its old place can look like a dead control here.
        var plain = parts
        if let icon = parts.icon, !icon.isLive { plain.icon = nil }
        let simpler = assemble(plain, spec: spec, family: family)
        return DesignRules.check(simpler).findings.count < DesignRules.check(full).findings.count ? simpler : full
    }

    /// A Lock Screen design as a home layout, enlarged: circular becomes small, the others medium.
    public static func home(from spec: WidgetSpec) -> WidgetSpec {
        guard spec.family.isLockScreen else { return spec }
        return spec.scaledLayout(to: spec.family == .circular ? .small : .medium)
    }

    /// Whether a layer of `spec` reads the field `key`.
    public static func uses(_ key: String, in spec: WidgetSpec) -> Bool {
        guard let json = try? String(decoding: JSONEncoder().encode(spec.layers), as: UTF8.self) else { return true }
        return ["field", "days", "tz", "app", "stock", "feed"].contains { json.range(of: "\\{\\{\\s*\($0)\\.\(key)[\\s.}]", options: .regularExpression) != nil }
    }

    // MARK: Content

    /// One place in the layout: a layer, or the layers that take turns there by `when`.
    struct Slot {
        var layers: [Layer]
        var frame: Frame
        var score = 0.0

        var isLive: Bool {
            layers.contains { layer in
                switch layer.content {
                case .icon(let icon): !Bindings.names(in: icon.symbol).isEmpty
                case .text(let text): text.live != nil || text.value.allValues.contains { !Bindings.names(in: $0).isEmpty }
                default: false
                }
            }
        }
    }

    struct Control {
        var icon: Slot
        var button: ButtonLayer
    }

    struct Parts {
        /// Best first.
        var texts: [Slot] = []
        var icon: Slot?
        var controls: [Control] = []
        /// A number 0…1 binding, as written (`{{battery.level}}`).
        var level: String?
        var clock: AnalogClockLayer?
        /// A tap on the whole widget.
        var tap: ButtonLayer?
        var photo: ImageLayer?

        // swiftlint:disable:next cyclomatic_complexity
        init(_ spec: WidgetSpec) {
            let items = AutoWire.walk(spec.layers)
            let canvas = Double(spec.canvas.width * spec.canvas.height)
            var icons: [Slot] = []
            var buttons: [(frame: Frame, button: ButtonLayer)] = []
            for item in items {
                switch item.layer.content {
                case .text(let text): add(text, item)
                case .list(let list): add(list, frame: item.frame)
                case .calendarMonth: addText("{{date.d}} {{date.MMM}}", frame: item.frame, size: 20)
                case .forecastRow where !spec.allLayers.contains(where: Self.showsTemperature):
                    addText("{{weather.temp}}°", frame: item.frame, size: 20)
                case .icon: Self.join(item.layer, frame: item.frame, into: &icons)
                case .button(let button): buttons.append((item.frame, button))
                case .analogClock(let layer): clock = clock ?? layer
                case .ring(let ring): setLevel(ring.progress)
                case .progressBar(let bar): setLevel(bar.progress)
                case .dotGrid(let grid): setLevel(grid.values)
                case .shape(let shape): setLevel(shape.progress ?? "")
                case .states(let states): if states.set?.hasPrefix("battery.") == true { setLevel("{{battery.level}}") }
                case .image(let image): if image.source == "user_image" { photo = photo ?? image }
                default: break
                }
            }
            for (frame, button) in buttons {
                if frame.w * frame.h > canvas * 0.6 {
                    tap = tap ?? button
                } else if let index = icons.firstIndex(where: { AutoWire.Run.inside($0.frame, frame) }) {
                    controls.append(Control(icon: icons.remove(at: index), button: button))
                }
            }
            keepCounters(spec.state ?? [])
            // Play, previous and next before the rest; three fit.
            let media = controls.filter { MediaControl.isTransport($0.button.action.rawValue) }
            controls = Array((media.isEmpty ? controls : media).prefix(3))
            icon = icons.first(where: \.isLive) ?? icons.first
            if level == "{{battery.level}}", icon?.isLive != true {
                icon = Slot(layers: [Layer(frame: Frame(x: 0, y: 0, w: 1, h: 1), content: .icon(IconLayer(symbol: "{{battery.symbol}}", size: 12, color: LockScreenLayout.ink)))],
                            frame: Frame(x: 0, y: 0, w: 1, h: 1))
            }
            texts = texts.enumerated().sorted { a, b in
                a.element.score == b.element.score ? a.offset < b.offset : a.element.score > b.element.score
            }.map(\.element)
        }

        /// A widget's own buttons need their reading beside them (ADR-065): the text that shows what the first one changes leads, and
        /// a button of something else (the coffee beside the water) stays on the Home Screen, where its number is.
        private mutating func keepCounters(_ variables: [StateVariable]) {
            func targets(_ control: Control) -> Set<String>? {
                guard control.button.action.rawValue == "state.run", let run = control.button.arg else { return nil }
                return StateProgram(run)?.targets.reduce(into: []) { $0.insert($1) }
            }
            guard !variables.isEmpty, let first = controls.lazy.compactMap(targets).first else { return }
            func read(by slot: Slot) -> Set<String> {
                var found = Set<String>()
                var next = slot.layers.flatMap { layer -> [String] in
                    guard case .text(let text) = layer.content else { return [] }
                    return text.value.allValues.flatMap { Bindings.names(in: $0) }.filter { $0.hasPrefix("state.") }.map { String($0.dropFirst(6).prefix { $0 != "." }) }
                }
                while let key = next.popLast() {
                    guard found.insert(key).inserted, let formula = variables.first(where: { $0.key == key })?.formula else { continue }
                    next += formula.split { " ()".contains($0) }.map { String($0.prefix { $0 != "." }) }.filter { name in variables.contains { $0.key == name } }
                }
                return found
            }
            for index in texts.indices where !read(by: texts[index]).isDisjoint(with: first) { texts[index].score += 200 }
            let leading = texts.max { $0.score < $1.score }.map(read) ?? []
            controls.removeAll { control in targets(control).map { $0.isDisjoint(with: leading) } ?? false }
        }

        static func showsTemperature(_ layer: Layer) -> Bool {
            guard case .text(let text) = layer.content else { return false }
            return text.value.allValues.contains { $0.contains("{{weather.temp}}") }
        }

        private mutating func setLevel(_ value: String) {
            guard level == nil, let raw = Bindings.soleBinding(value),
                  Bindings.Name(raw)?.builtinKind == .number else { return }
            level = value.trimmingCharacters(in: .whitespaces)
        }

        /// Adds a layer; layers with a condition in the same place are one slot.
        static func join(_ layer: Layer, frame: Frame, score: Double = 0, into slots: inout [Slot]) {
            if layer.when != nil, let index = slots.firstIndex(where: { $0.frame == frame && $0.layers.allSatisfy { $0.when != nil } }) {
                slots[index].layers.append(layer)
            } else {
                slots.append(Slot(layers: [layer], frame: frame, score: score))
            }
        }

        private mutating func addText(_ value: LocalizedText, frame: Frame, size: Double) {
            let text = TextLayer(value: value, font: FontSpec(family: "system", size: size), color: LockScreenLayout.ink)
            Self.join(Layer(frame: frame, content: .text(text)), frame: frame, score: 100 + size, into: &texts)
        }

        private mutating func add(_ list: ListLayer, frame: Frame) {
            let height = frame.h / Double(max(list.items.count, 1))
            for (index, item) in list.items.prefix(3).enumerated() {
                let row = Frame(x: frame.x, y: frame.y + Double(index) * height, w: frame.w, h: height)
                let detail = item.detail ?? .plain("")
                func joined(_ language: String) -> String {
                    [item.title, detail].map { $0.resolved(language: language) }.filter { !$0.isEmpty }.joined(separator: " ")
                }
                addText(.localized(en: joined("en"), ar: joined("ar")), frame: row, size: list.font.size - Double(index))
            }
        }

        private mutating func add(_ text: TextLayer, _ item: AutoWire.Found) {
            let english = text.value.resolved(language: "en").trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.live != nil || !english.isEmpty else { return }
            let names = Bindings.names(in: english)
            // A bullet, an arrow or a play glyph is decoration here.
            if text.live == nil, names.isEmpty, !english.contains(where: { $0.isLetter || $0.isNumber }) { return }
            let isRepeated = texts.flatMap(\.layers).contains { layer in
                guard case .text(let other) = layer.content else { return false }
                return other.value == text.value && other.live == text.live
            }
            if isRepeated { return }
            var score = min(text.font.size, 90)
            if text.live != nil || !names.isEmpty { score += 100 }
            // One of many in a row: days of the week, hours of a forecast.
            if names.contains(where: { $0.hasPrefix("week.d") || $0.hasPrefix("hourly.") || $0.hasPrefix("forecast.") }) { score -= 150 }
            var copy = TextLayer(value: text.value, font: text.font, color: LockScreenLayout.ink, live: text.live)
            copy.textCase = text.textCase
            Self.join(Layer(frame: item.frame, when: item.layer.when, content: .text(copy)), frame: item.frame, score: score, into: &texts)
        }
    }

    // MARK: Layouts

    private static func assemble(_ parts: Parts, spec: WidgetSpec, family: SpecFamily) -> WidgetSpec {
        var result = spec
        result.family = family
        result.sizes = nil
        result.card = nil
        result.decorative = nil
        result.background = Background(type: .solid, color: "#000000")
        var layers = switch family {
        case .circular: circular(parts)
        case .rectangular: rectangular(parts)
        default: inline(parts)
        }
        if layers.isEmpty {
            // Nothing readable (a photo, a drawing): the design's name.
            let canvas = family.canvas
            layers = text(Slot(layers: [Layer(frame: Frame(x: 0, y: 0, w: 1, h: 1), content: .text(
                TextLayer(value: spec.name, font: FontSpec(family: "system", size: 14), color: LockScreenLayout.ink)))], frame: Frame(x: 0, y: 0, w: 1, h: 1)),
                          Frame(x: 4, y: 4, w: canvas.width - 8, h: canvas.height - 8), size: 14, align: .center, lines: 2)
        }
        if let tap = parts.tap, family != .inline || NativeActions.app.contains(tap.action.rawValue), !layers.contains(where: { if case .button = $0.content { true } else { false } }) {
            layers.append(Layer(frame: Frame(x: 0, y: 0, w: family.canvas.width, h: family.canvas.height), content: .button(tap)))
        }
        result.layers = layers
        return result
    }

    private static func circular(_ parts: Parts) -> [Layer] {
        let play = parts.controls.first { $0.button.action.rawValue == "media.playPause" }
        let hasValue = parts.level != nil || parts.texts.first?.isLive == true
        if let control = play ?? (hasValue ? nil : parts.controls.first) {
            var layers = icon(control.icon, Frame(x: 22, y: 22, w: 32, h: 32), size: 30)
            layers.append(Layer(frame: Frame(x: 0, y: 0, w: 76, h: 76), content: .button(control.button)))
            return layers
        }
        if let clock = parts.clock { return [Layer(frame: Frame(x: 2, y: 2, w: 72, h: 72), content: .analogClock(plain(clock)))] }
        if let level = parts.level {
            let ring = RingLayer(progress: level, color: LockScreenLayout.ink, trackColor: faint, lineWidth: 6)
            let value = levelText(parts, level)
            var layers = [Layer(frame: Frame(x: 3, y: 3, w: 70, h: 70), content: .ring(ring))]
            if let slot = parts.icon { layers += icon(slot, Frame(x: 30, y: 16, w: 16, h: 16), size: 14) }
            let top: Double = parts.icon == nil ? 25 : 33
            layers += text(value, Frame(x: 14, y: top, w: 48, h: 26), size: 20, weight: .semibold, align: .center)
            return layers
        }
        guard let best = parts.texts.first else {
            if let slot = parts.icon { return icon(slot, Frame(x: 18, y: 18, w: 40, h: 40), size: 36) }
            if let photo = parts.photo {
                return [Layer(frame: Frame(x: 2, y: 2, w: 72, h: 72), content: .image(ImageLayer(source: photo.source, fit: .fill, mask: .circle, filter: photo.filter)))]
            }
            return []
        }
        if let slot = parts.icon {
            var layers = icon(slot, Frame(x: 26, y: 9, w: 24, h: 24), size: 21)
            layers += text(best, Frame(x: 6, y: 36, w: 64, h: 28), size: 21, weight: .semibold, align: .center)
            return layers
        }
        guard parts.texts.count > 1 else { return text(best, Frame(x: 6, y: 20, w: 64, h: 36), size: 24, weight: .semibold, align: .center) }
        var layers = text(best, Frame(x: 6, y: 14, w: 64, h: 30), size: 23, weight: .semibold, align: .center)
        layers += text(parts.texts[1], Frame(x: 10, y: 45, w: 56, h: 18), size: 12, align: .center)
        return layers
    }

    private static func rectangular(_ parts: Parts) -> [Layer] {
        if parts.controls.count > 1 || (parts.controls.count == 1 && parts.texts.first?.isLive != true && parts.level == nil) {
            let centers: [Double] = switch parts.controls.count { case 1: [86]; case 2: [50, 122]; default: [30, 86, 142] }
            let title = parts.texts.first.map { text($0, Frame(x: 2, y: 0, w: 168, h: 22), size: 14, weight: .semibold, align: .center) } ?? []
            let y = title.isEmpty ? 16.0 : 26.0
            var layers: [Layer] = title
            for (control, center) in zip(parts.controls, centers) {
                layers += icon(control.icon, Frame(x: center - 11, y: y + 11, w: 22, h: 22), size: 20)
                layers.append(Layer(frame: Frame(x: center - 22, y: y, w: 44, h: 44), content: .button(control.button)))
            }
            return layers
        }
        if let clock = parts.clock {
            let date: [Slot] = parts.texts.isEmpty ? [slot("{{date.EEE}}", 18), slot("{{date.d}} {{date.MMM}}", 14)] : Array(parts.texts.prefix(2))
            var layers = [Layer(frame: Frame(x: 2, y: 3, w: 70, h: 70), mirror: true, content: .analogClock(plain(clock)))]
            layers += lines(date, x: 80, width: 90, top: 0, height: 76)
            return layers
        }
        var layers: [Layer] = []
        var height = 76.0
        var texts = parts.texts
        if let level = parts.level {
            height = 58
            layers.append(Layer(frame: Frame(x: 4, y: 62, w: 164, h: 8), mirror: true,
                                content: .progressBar(ProgressBarLayer(progress: level, color: LockScreenLayout.ink, trackColor: faint))))
            let value = levelText(parts, level)
            texts = [value] + texts.filter { $0.frame != value.frame }
        }
        guard !texts.isEmpty else {
            guard let slot = parts.icon else { return layers }
            return layers + icon(slot, Frame(x: 66, y: 18, w: 40, h: 40), size: 36)
        }
        var left = 4.0
        if let slot = parts.icon {
            layers += icon(slot, Frame(x: 4, y: (height - 30) / 2, w: 30, h: 30), size: 26, mirror: true)
            left = 42
        }
        let shown = Array(texts.prefix(parts.level == nil ? 3 : 2))
        layers += lines(shown, x: left, width: 170 - left, top: 0, height: height)
        return layers
    }

    /// Inline shows one text and one symbol, whatever the spec holds (`InlineSpecLine`).
    private static func inline(_ parts: Parts) -> [Layer] {
        var line = parts.texts.first
        if line?.isLive != true {
            if let level = parts.level { line = levelText(parts, level) }
            else if parts.clock != nil { line = slot("{{time.hh}}:{{time.mm}}", 14) }
        }
        guard var line else { return parts.icon.map { icon($0, Frame(x: 110, y: 2, w: 20, h: 20), size: 14) } ?? [] }
        line.layers = line.layers.map(withoutTicking)
        if line.isLive, line.layers.count == 1, let second = parts.texts.dropFirst().first(where: { $0.isLive && $0.layers.count == 1 && $0.frame != line.frame && $0.score > 100 }) {
            line.layers[0] = joined(line.layers[0], withoutTicking(second.layers[0]))
        }
        let symbol = parts.icon.map { icon($0, Frame(x: 2, y: 2, w: 20, h: 20), size: 14, mirror: true) } ?? []
        let left: Double = symbol.isEmpty ? 2 : 26
        return symbol + text(line, Frame(x: left, y: 1, w: 238 - left, h: 22), size: 14, mirror: true)
    }

}

extension LockScreenLayout {
    // MARK: Pieces

    private static func slot(_ value: LocalizedText, _ size: Double) -> Slot {
        let frame = Frame(x: 0, y: 0, w: 1, h: 1)
        return Slot(layers: [Layer(frame: frame, content: .text(TextLayer(value: value, font: FontSpec(family: "system", size: size), color: LockScreenLayout.ink)))],
                    frame: frame, score: size)
    }

    /// The design's own text for its level, else the level as a percent.
    private static func levelText(_ parts: Parts, _ level: String) -> Slot {
        let name = Bindings.soleBinding(level) ?? ""
        let own = parts.texts.first { slot in
            slot.layers.contains { layer in
                guard case .text(let text) = layer.content else { return false }
                return Bindings.names(in: text.value.resolved(language: "en")).contains(name)
            }
        }
        if let own { return own }
        let isShare = Capabilities.binding(name)?.isShare ?? false
        return !isShare ? parts.texts.first ?? slot(.plain(level), 20) : slot(.plain(level + "%"), 20)
    }

    /// Up to three lines, in the design's reading order, the most important one larger.
    private static func lines(_ slots: [Slot], x: Double, width: Double, top: Double, height: Double) -> [Layer] {
        guard let best = slots.first else { return [] }
        let ordered = slots.enumerated().sorted { a, b in
            let (first, second) = (a.element.frame, b.element.frame)
            if first.y != second.y { return first.y < second.y }
            return first.x == second.x ? a.offset < b.offset : first.x < second.x
        }.map(\.element)
        let small = height < 60 ? 18.0 : 20.0
        let large = slots.count == 1 ? 34.0 : 30.0
        let total = large + Double(slots.count - 1) * small
        var y = top + (height - total) / 2
        var isBestPlaced = false
        return ordered.flatMap { slot -> [Layer] in
            let isBest = !isBestPlaced && slot.frame == best.frame && slot.score == best.score
            if isBest { isBestPlaced = true }
            let lineHeight = isBest ? large : small
            defer { y += lineHeight }
            let size: Double = isBest ? (slots.count == 1 ? 24 : 21) : 13
            return text(slot, Frame(x: x, y: y, w: width, h: lineHeight), size: size, weight: isBest ? .bold : .medium, mirror: true)
        }
    }

    private static func text(_ slot: Slot, _ frame: Frame, size: Double, weight: FontWeightName = .medium, align: TextAlign? = nil,
                             lines: Int = 1, mirror: Bool? = nil) -> [Layer] {
        slot.layers.compactMap { layer in
            guard case .text(var text) = layer.content else { return nil }
            text.font = FontSpec(family: "system", size: size, weight: weight)
            text.color = ink
            text.align = align
            text.maxLines = lines
            return Layer(frame: frame, mirror: mirror, when: layer.when, content: .text(text))
        }
    }

    private static func icon(_ slot: Slot, _ frame: Frame, size: Double, mirror: Bool? = nil) -> [Layer] {
        slot.layers.compactMap { layer in
            guard case .icon(let icon) = layer.content else { return nil }
            return Layer(frame: frame, mirror: mirror, when: layer.when, content: .icon(IconLayer(symbol: icon.symbol, size: size, color: LockScreenLayout.ink)))
        }
    }

    /// Only the tint shows on the Lock Screen: white hands and marks, no face.
    private static func plain(_ clock: AnalogClockLayer) -> AnalogClockLayer {
        var copy = clock
        copy.faceColor = nil
        copy.tickColor = quiet
        copy.hourColor = ink
        copy.minuteColor = ink
        copy.accentColor = ink
        copy.seconds = nil
        return copy
    }

    /// Inline ignores `live`, so a ticking text becomes a plain value.
    private static func withoutTicking(_ layer: Layer) -> Layer {
        guard case .text(var text) = layer.content, let live = text.live else { return layer }
        text.live = nil
        if text.value.allValues.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            let target = live.target.flatMap(Bindings.soleBinding) ?? ""
            if live.kind == .time {
                text.value = "{{time.hh}}:{{time.mm}}"
            } else if target.hasPrefix("field.") {
                let days = "{{days.\(target.dropFirst("field.".count))}}"
                text.value = .localized(en: "\(days) days", ar: "\(days) يوم")
            } else if let value = live.target {
                text.value = .plain(value)
            }
        }
        var copy = layer
        copy.content = .text(text)
        return copy
    }

    private static func joined(_ first: Layer, _ second: Layer) -> Layer {
        guard case .text(var text) = first.content, case .text(let other) = second.content else { return first }
        func both(_ language: String) -> String {
            text.value.resolved(language: language) + " · " + other.value.resolved(language: language)
        }
        text.value = .localized(en: both("en"), ar: both("ar"))
        var copy = first
        copy.content = .text(text)
        return copy
    }
}

// MARK: - Moving a design between the screens

extension SavedDesign {
    /// Key of the home layout in `parked`; Lock Screen layouts use their family.
    static let homeKey = "home"

    private var placeKey: String { spec.family.isLockScreen ? spec.family.rawValue : Self.homeKey }

    /// The design on another screen (ADR-042): `nil` = the Home Screen, else a Lock Screen family. The layout
    /// left behind is kept, so moving back restores it with its sizes and edits. A Lock Screen layout the
    /// user never edited isn't kept: it is made again from the home layout as it is then.
    public func moved(to family: SpecFamily?) -> SavedDesign {
        let target = family.map(\.rawValue) ?? Self.homeKey
        guard target != placeKey, family?.isLockScreen ?? true else { return self }
        var layouts = parked ?? [:]
        let home = spec.family.isLockScreen ? layouts[Self.homeKey] : spec
        if let home, spec.family.isLockScreen, LockScreenLayout.make(from: home, family: spec.family).layers == spec.layers {
            layouts[placeKey] = nil
        } else {
            layouts[placeKey] = spec
        }
        var next: WidgetSpec
        if let kept = layouts[target] {
            next = kept
        } else if let family {
            next = LockScreenLayout.make(from: home ?? spec, family: family)
        } else {
            next = LockScreenLayout.home(from: spec)
        }
        layouts[target] = nil
        // The other Lock Screen shapes open the same app or link (ADR-043).
        if spec.family.isLockScreen, next.family.isLockScreen, WidgetTap.button(in: next) == nil,
           let tap = WidgetTap.button(in: spec)?.button, !NativeActions.widgetExtension.contains(tap.action.rawValue) {
            WidgetTap.insert(tap, in: &next)
        }
        // A parked layout may predate a goal or reset edit. Keep its own keys and
        // take the current definition of each shared key, including formula inputs.
        if let current = spec.state, !current.isEmpty {
            let active = Set(current.map(\.key))
            let additional = (next.state ?? []).filter { !active.contains($0.key) }
            next.state = current + additional
        }
        // Fields added since then keep their values.
        next.fields += spec.fields.filter { next.field($0.key) == nil }
        var copy = self
        copy.spec = next
        copy.parked = layouts.isEmpty ? nil : layouts
        return copy
    }

    /// The home size this design had or has.
    public var homeFamily: SpecFamily? {
        spec.family.isLockScreen ? parked?[Self.homeKey]?.family : spec.family
    }
}
