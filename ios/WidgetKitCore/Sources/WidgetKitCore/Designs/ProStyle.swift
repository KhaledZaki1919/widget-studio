import Foundation

/// The editor's Pro tools (ADR-048). They only write what the spec already has, so a design made with them draws
/// everywhere, keeps drawing after Pro ends, and stays editable.
public enum ProTool: String, Sendable, CaseIterable, Codable {
    case gradient, typography, depth, layout
}

public enum ProStyle {
    public struct Gradient: Sendable, Equatable, Identifiable {
        public let id: String
        public let name: LocalizedText
        public let theme: SpecTheme
        public let colors: [String]
        public let angle: Double
        public let ink: String
        public let muted: String
        public let accent: String
    }

    public static let gradients: [Gradient] = [
        Gradient(id: "ember", name: .localized(en: "Ember", ar: "جمرة"), theme: .dark, colors: ["#3A0B12", "#C22A1E"], angle: 60,
                 ink: "#FFFFFF", muted: "#F0B9B0", accent: "#FFD166"),
        Gradient(id: "aurora", name: .localized(en: "Aurora", ar: "شفق"), theme: .dark, colors: ["#0B1B3A", "#0F6E72"], angle: 70,
                 ink: "#FFFFFF", muted: "#A9D6D5", accent: "#7CF5C4"),
        Gradient(id: "dusk", name: .localized(en: "Dusk", ar: "غسق"), theme: .dark, colors: ["#1B1440", "#7A2E6B"], angle: 80,
                 ink: "#FFFFFF", muted: "#D3B6DA", accent: "#FFB86B"),
        Gradient(id: "graphite", name: .localized(en: "Graphite", ar: "جرافيت"), theme: .dark, colors: ["#0E0E0E", "#34363B"], angle: 90,
                 ink: "#FFFFFF", muted: "#A6A9B0", accent: "#E2231A"),
        Gradient(id: "dawn", name: .localized(en: "Dawn", ar: "فجر"), theme: .light, colors: ["#FFE9D6", "#F7B7A3"], angle: 90,
                 ink: "#3A1A14", muted: "#8C5A4C", accent: "#B3261E"),
        Gradient(id: "ice", name: .localized(en: "Ice", ar: "جليد"), theme: .light, colors: ["#F2F7FF", "#BFD6F2"], angle: 75,
                 ink: "#12233D", muted: "#54698A", accent: "#1F5FD0"),
    ]

    public struct Typeface: Sendable, Equatable, Identifiable {
        public let id: String
        public let name: LocalizedText
        /// Texts at least 60% as large as the largest one, and the rest.
        public let display: FontSpec
        public let body: FontSpec
        public let tracking: Double?
    }

    public static let typefaces: [Typeface] = [
        Typeface(id: "editorial", name: .localized(en: "Editorial", ar: "تحريري"), display: FontSpec(family: "serif-display", size: 0),
                 body: FontSpec(family: "system-serif", size: 0, weight: .medium), tracking: nil),
        Typeface(id: "poster", name: .localized(en: "Poster", ar: "ملصق"), display: FontSpec(family: "condensed", size: 0, weight: .bold),
                 body: FontSpec(family: "system", size: 0, weight: .semibold), tracking: 0.5),
        Typeface(id: "matrix", name: .localized(en: "Dot matrix", ar: "نقطي"), display: FontSpec(family: "dot", size: 0, weight: .black),
                 body: FontSpec(family: "system-mono", size: 0, weight: .medium), tracking: nil),
        Typeface(id: "soft", name: .localized(en: "Soft", ar: "ناعم"), display: FontSpec(family: "system-rounded", size: 0, weight: .bold),
                 body: FontSpec(family: "system-rounded", size: 0, weight: .medium), tracking: nil),
        Typeface(id: "note", name: .localized(en: "Handwritten", ar: "خط اليد"), display: FontSpec(family: "hand", size: 0),
                 body: FontSpec(family: "hand", size: 0), tracking: nil),
    ]

    public enum Depth: String, Sendable, CaseIterable, Identifiable {
        case flat, soft, lifted, glow
        public var id: String { rawValue }
    }

    // MARK: Applying

    public static func apply(_ gradient: Gradient, to design: SavedDesign) -> SavedDesign {
        var result = background(colors: gradient.colors, angle: gradient.angle, in: design)
        result.theme = gradient.theme
        result.colors["bg"] = gradient.colors.first
        result.colors["fg"] = gradient.ink
        result.colors["muted"] = gradient.muted
        result.colors["accent"] = gradient.accent
        return result
    }

    /// The user's own two or three colors.
    public static func background(colors: [String], angle: Double, in design: SavedDesign) -> SavedDesign {
        mapLayouts(design) { layout in
            layout.background = Background(type: .gradient, colors: colors, angle: angle, outerColor: layout.background.outerColor,
                                           cardShape: layout.background.cardShape)
        }
    }

    public static func apply(_ typeface: Typeface, to design: SavedDesign) -> SavedDesign {
        mapLayouts(design) { layout in
            var largest = 0.0
            mapTexts(&layout.layers) { largest = max(largest, $0.font.size) }
            mapTexts(&layout.layers) { text in
                let chosen = text.font.size >= largest * 0.6 ? typeface.display : typeface.body
                text.font = FontSpec(family: chosen.family, size: text.font.size, weight: chosen.weight)
                text.tracking = typeface.tracking
            }
        }
    }

    public static func apply(_ depth: Depth, to design: SavedDesign) -> SavedDesign {
        mapLayouts(design) { layout in
            for index in layout.layers.indices {
                switch layout.layers[index].content {
                case .button, .unknown, .spacer: continue
                default: break
                }
                layout.layers[index].shadow = switch depth {
                case .flat: nil
                case .soft: LayerShadow(color: "#00000059", radius: 4, y: 2)
                case .lifted: LayerShadow(color: "#00000080", radius: 9, y: 6)
                case .glow: LayerShadow(color: "@accent", radius: 8)
                }
            }
        }
    }

    /// Moves everything drawn toward the middle (`< 1`) or back out, staying on the canvas. Tap areas keep
    /// their size, so they never get too small to touch.
    public static func space(by factor: Double, in design: SavedDesign) -> SavedDesign {
        mapLayouts(design) { layout in
            let canvas = layout.canvas
            for index in layout.layers.indices {
                if case .button = layout.layers[index].content { continue }
                let frame = layout.layers[index].frame
                let next = Frame(x: canvas.width / 2 + (frame.x - canvas.width / 2) * factor, y: canvas.height / 2 + (frame.y - canvas.height / 2) * factor,
                                 w: frame.w * factor, h: frame.h * factor)
                layout.layers[index].frame = next.clamped(to: canvas)
                switch layout.layers[index].content {
                case .text(var text):
                    text.font.size = scaled(text.font.size, factor)
                    layout.layers[index].content = .text(text)
                case .icon(var icon):
                    icon.size = scaled(icon.size, factor)
                    layout.layers[index].content = .icon(icon)
                default: break
                }
            }
        }
    }

    private static func scaled(_ size: Double, _ factor: Double) -> Double { min(max(size * factor, 6), 200) }

    // MARK: What is still there

    /// The tools of `used` whose effect differs from the design as it was opened. Undoing or replacing the effect
    /// makes saving free again; an effect the design already had never counts.
    public static func pending(_ used: Set<ProTool>, from original: SavedDesign, to current: SavedDesign) -> Set<ProTool> {
        used.filter { trace($0, original) != trace($0, current) }
    }

    /// Takes the effects of `tools` off again and keeps every other edit. Layers added or removed since can't be matched, so
    /// their size keeps its styles (Undo still works).
    public static func removing(_ tools: Set<ProTool>, from current: SavedDesign, original: SavedDesign) -> SavedDesign {
        var result = mapLayouts(current) { layout in
            guard original.spec.hasLayout(for: layout.family) || original.spec.family == layout.family else { return }
            let before = original.spec.layout(for: layout.family)
            if tools.contains(.gradient) { layout.background = before.background }
            guard before.layers.count == layout.layers.count, before.family == layout.family else { return }
            for index in layout.layers.indices where before.layers[index].content.typeName == layout.layers[index].content.typeName {
                if tools.contains(.depth) { layout.layers[index].shadow = before.layers[index].shadow }
                if tools.contains(.layout) { layout.layers[index].frame = before.layers[index].frame }
            }
            if tools.contains(.typography) || tools.contains(.layout) {
                var fonts: [(FontSpec, Double?)] = []
                var old = before.layers
                mapTexts(&old) { fonts.append(($0.font, $0.tracking)) }
                var index = 0
                var count = 0
                mapTexts(&layout.layers) { _ in count += 1 }
                guard count == fonts.count else { return }
                mapTexts(&layout.layers) { text in
                    let size = tools.contains(.layout) ? fonts[index].0.size : text.font.size
                    if tools.contains(.typography) {
                        text.font = FontSpec(family: fonts[index].0.family, size: size, weight: fonts[index].0.weight)
                        text.tracking = fonts[index].1
                    } else {
                        text.font.size = size
                    }
                    index += 1
                }
            }
        }
        if tools.contains(.gradient) { (result.theme, result.colors) = (original.theme, original.colors) }
        return result
    }

    private static func trace(_ tool: ProTool, _ design: SavedDesign) -> [String] {
        design.spec.allLayouts.sorted { $0.family.rank < $1.family.rank }.flatMap { layout -> [String] in
            switch tool {
            case .gradient: return ["\(layout.background)"]
            case .typography:
                var fonts: [String] = []
                var layers = layout.layers
                mapTexts(&layers) { fonts.append("\($0.font.family) \($0.font.weight?.rawValue ?? "") \($0.tracking ?? 0)") }
                return fonts
            case .depth: return layout.layers.map { "\(String(describing: $0.shadow))" }
            case .layout: return layout.layers.map { "\($0.frame)" }
            }
        }
    }

    // MARK: Walking a design

    /// Every size on this screen, so one tap styles them all.
    static func mapLayouts(_ design: SavedDesign, _ change: (inout WidgetSpec) -> Void) -> SavedDesign {
        var result = design
        // The main layout first: the other sizes store a background only when it differs from it.
        var changed: [(SpecFamily, WidgetSpec)] = []
        for family in design.spec.layoutFamilies {
            var layout = design.spec.layout(for: family)
            change(&layout)
            changed.append((family, layout))
        }
        for (family, layout) in changed where family == design.spec.family { result.spec.setLayout(layout, for: family) }
        for (family, layout) in changed where family != design.spec.family { result.spec.setLayout(layout, for: family) }
        return result
    }

    static func mapTexts(_ layers: inout [Layer], _ change: (inout TextLayer) -> Void) {
        for index in layers.indices {
            switch layers[index].content {
            case .text(var text):
                change(&text)
                layers[index].content = .text(text)
            case .stack(var stack):
                mapTexts(&stack.children, change)
                layers[index].content = .stack(stack)
            default: break
            }
        }
    }
}
