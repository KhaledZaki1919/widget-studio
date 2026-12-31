import SwiftUI

/// Draws a validated spec (brief §3.2). The same view renders the in-app preview and the real
/// widget, so the preview is exact. Positions are canvas units scaled uniformly to the space
/// offered.
///
/// RTL (ADR-010): the canvas is always laid out left-to-right and nothing is ever flipped like an
/// image, so text, digits and clocks keep their shape. In Arabic, a layer with `mirror: true`
/// moves to the mirrored frame and swaps its own alignment and item order (`LayerView.mirrored`).
/// Layers without `mirror` stay exactly where they are.
public struct SpecView: View {
    let spec: WidgetSpec
    let context: RenderContext
    /// False inside a widget, which draws `SpecBackground` through `containerBackground`.
    let drawsBackground: Bool

    /// `spec` may use color tokens; they are resolved here for `context.theme ?? spec.theme`.
    public init(spec: WidgetSpec, context: RenderContext, drawsBackground: Bool = true) {
        self.spec = spec.resolvingTokens(theme: context.theme, overrides: context.tokenOverrides)
        self.context = context
        self.drawsBackground = drawsBackground
    }

    public var body: some View {
        GeometryReader { proxy in
            let family = spec.family.canvas
            // A spec shown in a larger widget is scaled uniformly and centered (ADR-011).
            let scale = min(proxy.size.width / family.width, proxy.size.height / family.height)
            // ADR-029: layers live in the card's own canvas, placed where the card sits in the widget.
            let card = spec.cardFrame
            let canvas = spec.canvas
            // ADR-051: a layout without a card of its own reaches every edge, whatever the phone's proportions.
            let edges = spec.edgeScale(in: proxy.size)
            let across = edges?.width ?? scale
            let down = edges?.height ?? scale
            let resolver = BindingResolver(spec: spec, context: context)
            // ADR-068: small tap areas grow to a fingertip.
            let taps = TapAreas.areas(in: spec, resolver: resolver, arabic: context.isArabic,
                                      least: CGSize(width: TapAreas.least / max(across, 0.1), height: TapAreas.least / max(down, 0.1)))
            ZStack {
                if drawsBackground {
                    SpecBackground(spec: spec)
                }
                ZStack(alignment: .topLeading) {
                    ForEach(Array(spec.layers.enumerated()), id: \.offset) { index, layer in
                        if layer.when.map(resolver.isSatisfied) ?? true {
                            let mirrored = context.isArabic && layer.mirror == true
                            let frame = taps[index] ?? (mirrored ? layer.frame.mirrored(canvasWidth: canvas.width) : layer.frame)
                            LayerView(layer: layer, resolver: resolver, scale: scale, mirrored: mirrored)
                                .modifier(TapFeedback(isChanging: TapFeedback.changes(layer)))
                                .frame(width: frame.w * (layer.keepsShape ? scale : across), height: frame.h * (layer.keepsShape ? scale : down))
                                .modifier(LayerRotation(degrees: layer.rotation.flatMap(resolver.number)))
                                .opacity(layer.opacity ?? 1)
                                .position(x: (frame.x + frame.w / 2) * across, y: (frame.y + frame.h / 2) * down)
                        }
                    }
                }
                .frame(width: canvas.width * across, height: canvas.height * down)
                .offset(x: (card.x + card.w / 2 - family.width / 2) * scale, y: (card.y + card.h / 2 - family.height / 2) * scale)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        // Tinted and Clear home screens: the accented variant of every layer (ADR-023).
        .modifier(AccentedModeReader())
        // Absolute canvas coordinates, whatever the host's direction.
        .environment(\.layoutDirection, .leftToRight)
        // Live texts (time, relative, timer) format in the spec's language with Latin digits.
        .environment(\.locale, context.locale)
        .environment(\.timeZone, context.timeZone)
        .environment(\.colorScheme, spec.theme == .dark ? .dark : .light)
    }
}

/// A frosted panel (ADR-023): a neutral base for the theme, the translucent tint, a sheen from
/// the top leading corner and a thin light border inside the edge.
struct GlassBackground: View {
    let tint: String?
    let dark: Bool

    var body: some View {
        ZStack {
            Color(hex: dark ? "#1C1F24" : "#E4E7EB")
            Color(hex: tint ?? "#FFFFFF2E")
            LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0)], startPoint: .topLeading, endPoint: .center)
            ContainerRelativeShape().strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
        }
    }
}

/// Between a tap and the widget's next picture (ADR-068), iOS shows that the values a tap can change are about to change.
/// The tap areas are invisible, so without it nothing said whether the first tap had arrived. Outside a widget it does nothing.
struct TapFeedback: ViewModifier {
    let isChanging: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if isChanging { content.invalidatableContent() } else { content }
    }

    private static let sources = ["state.", "counter.", "stopwatch.", "timer.", "tasks.", "media.playing", "media.symbol", "media.title"]

    /// Whether a layer shows something a tap in the widget itself changes.
    static func changes(_ layer: Layer) -> Bool {
        DataRequirements.bindingNames(in: layer).contains { name in
            let name = name.trimmingCharacters(in: .whitespaces)
            return sources.contains { name.hasPrefix($0) }
        }
    }
}

/// Rotates only layers that declare `rotation`, so the others render without an extra transform.
struct LayerRotation: ViewModifier {
    let degrees: Double?

    @ViewBuilder func body(content: Content) -> some View {
        if let degrees {
            content.rotationEffect(.degrees(degrees))
        } else {
            content
        }
    }
}

/// The spec's background. With `outerColor` (circle templates), the widget is filled with the
/// outer color and the background is drawn as the largest centered circle (brief §2).
public struct SpecBackground: View {
    let spec: WidgetSpec

    /// Resolves color tokens for `theme` (else the spec's own theme).
    public init(spec: WidgetSpec, theme: SpecTheme? = nil, overrides: [String: String] = [:]) {
        self.spec = spec.resolvingTokens(theme: theme, overrides: overrides)
    }

    public var body: some View {
        if let card = spec.card, card.hasOuter || card.shape == CardSpec.Shape.none {
            CardBackground(spec: spec, card: card) { fill }
        } else if let outer = spec.background.outerColor {
            ZStack {
                Color(hex: outer)
                if spec.background.cardShape == .capsule {
                    // A pill card, inset a little so its round ends show inside the widget (ADR-024).
                    GeometryReader { proxy in
                        fill.clipShape(Capsule()).padding(min(proxy.size.width, proxy.size.height) * 0.04)
                    }
                } else {
                    fill.clipShape(Circle()).aspectRatio(1, contentMode: .fit)
                }
            }
        } else {
            fill
        }
    }

    @ViewBuilder private var fill: some View {
        switch spec.background.type {
        case .solid:
            Color(hex: spec.background.color ?? "#000000")
        case .glass:
            GlassBackground(tint: spec.background.color, dark: spec.theme == .dark)
        case .gradient:
            let angle = Angle(degrees: spec.background.angle ?? 90)
            let dx = cos(angle.radians) / 2
            let dy = sin(angle.radians) / 2
            LinearGradient(
                colors: (spec.background.colors ?? []).map { Color(hex: $0) },
                startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
                endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy)
            )
        }
    }
}

extension Color {
    /// A spec color; invalid strings (already rejected by the validator) draw as clear.
    public init(hex: String) {
        if let color = HexColor.parse(hex) {
            self.init(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
        } else {
            self = .clear
        }
    }
}

/// The card of ADR-029 inside the widget: the widget in `outerColor` (else the background's, else the
/// wallpaper token), the card's fill clipped to its outline at `cardFrame`. `none` draws the fill everywhere.
struct CardBackground<Fill: View>: View {
    let spec: WidgetSpec
    let card: CardSpec
    @ViewBuilder let fill: () -> Fill

    var body: some View {
        if card.shape == CardSpec.Shape.none {
            fill()
        } else {
            GeometryReader { proxy in
                let family = spec.family.canvas
                let scale = min(proxy.size.width / family.width, proxy.size.height / family.height)
                let frame = spec.cardFrame
                ZStack {
                    Color(hex: card.outerColor ?? spec.background.outerColor ?? SpecTokens.hex("outer", theme: spec.theme) ?? "#000000")
                    fill()
                        .frame(width: frame.w * scale, height: frame.h * scale)
                        .clipShape(CardOutline(card: card, scale: scale))
                        .offset(x: (frame.x + frame.w / 2 - family.width / 2) * scale, y: (frame.y + frame.h / 2 - family.height / 2) * scale)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
    }
}

/// One layer, filling the frame it is given. `mirrored` swaps leading/trailing alignment and
/// reverses horizontal item order; it never flips glyphs.
struct LayerView: View {
    let layer: Layer
    let resolver: BindingResolver
    let scale: CGFloat
    let mirrored: Bool

    var body: some View {
        content.modifier(LayerEffectsModifier(layer: layer, scale: scale))
            // A picture drawn over a tap area took the tap (ADR-068).
            .allowsHitTesting(layer.content.takesTaps)
    }

    @ViewBuilder private var content: some View {
        switch layer.content {
        case .text(let text): TextLayerView(layer: text, resolver: resolver, scale: scale, mirrored: mirrored)
        case .image(let image):
            ImageLayerView(layer: image, image: Self.picture(image.source, resolver: resolver), scale: scale,
                           stand: Self.standIn(image.source, resolver: resolver))
        case .shape(let shape): ShapeLayerView(layer: shape, scale: scale, progress: shape.progress.flatMap(resolver.number))
        case .icon(let icon): IconLayerView(layer: icon, resolver: resolver, scale: scale)
        case .analogClock(let clock): AnalogClockView(layer: clock, resolver: resolver)
        case .dotGrid(let grid):
            DotGridView(layer: grid, levels: resolver.gridLevels(grid.values, cells: grid.rows * grid.cols, order: grid.order, columns: grid.cols), scale: scale,
                        mirrored: mirrored, maskName: DotGridLayout.maskName(grid.mask, resolver: resolver))
        case .dotBars(let bars): DotBarsView(layer: bars, resolver: resolver, scale: scale, mirrored: mirrored)
        case .ring(let ring): RingView(layer: ring, progress: resolver.number(ring.progress) ?? 0, scale: scale)
        case .forecastRow(let row): ForecastRowView(layer: row, resolver: resolver, scale: scale, mirrored: mirrored)
        case .button(let button): ButtonLayerView(layer: button, resolver: resolver)
        case .calendarMonth(let calendar): CalendarMonthView(layer: calendar, resolver: resolver, scale: scale, mirrored: mirrored)
        case .list(let list): ListLayerView(layer: list, resolver: resolver, scale: scale, mirrored: mirrored)
        case .progressBar(let bar):
            ProgressBarView(layer: bar, progress: resolver.number(bar.progress) ?? 0, scale: scale, mirrored: mirrored,
                            markers: bar.markers.map(resolver.levels) ?? [])
        case .stack(let stack): StackLayerView(layer: stack, resolver: resolver, scale: scale, mirrored: mirrored)
        case .states(let states): StatesLayerView(layer: states, frame: layer.frame, resolver: resolver)
        case .chart(let chart): ChartView(layer: chart, resolver: resolver, scale: scale, mirrored: mirrored)
        case .spacer, .unknown: Color.clear
        }
    }

    /// What stands in for a logo without a picture (ADR-042): the app's first letter, or the note of the
    /// Music app, the only player iOS shows.
    static func standIn(_ source: String, resolver: BindingResolver) -> ImageLayerView.StandIn {
        guard let raw = Bindings.soleBinding(source)?.trimmingCharacters(in: .whitespaces) else { return .symbol("photo") }
        if raw.hasPrefix("media.") { return .symbol("music.note") }
        guard case .appIcon(let key)? = Bindings.Name(raw) else { return .symbol("photo") }
        return AppMonogram.letter(app: resolver.fieldValue(key)).map { .letter($0) } ?? .symbol("app.fill")
    }

    /// The picture an image layer shows: the user's photo, the album art, or another image binding (ADR-029).
    static func picture(_ source: String, resolver: BindingResolver) -> CGImage? {
        guard let name = Bindings.soleBinding(source)?.trimmingCharacters(in: .whitespaces) else { return resolver.context.userImage }
        if name == "media.artwork" { return resolver.context.mediaArtwork }
        if case .appIcon(let key)? = Bindings.Name(name), let app = resolver.fieldValue(key) {
            return resolver.context.images["app.\(app).icon"] ?? resolver.context.images[name]
        }
        return resolver.context.images[name]
    }
}
