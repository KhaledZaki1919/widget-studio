import SwiftUI

struct TextLayerView: View {
    let layer: TextLayer
    let resolver: BindingResolver
    let scale: CGFloat
    /// Swaps leading and trailing alignment (RTL `mirror`); the text itself is never flipped.
    let mirrored: Bool
    /// The axes the text fills (its frame); inside a stack it keeps its natural size (M6.1).
    var fill: Axis.Set = [.horizontal, .vertical]
    @Environment(\.specAccented) private var accented

    var body: some View {
        let raw = layer.value.resolved(language: resolver.context.language)
        let value = BidiText.isolatingNumbers(SpecText.cased(resolver.render(raw), layer.textCase, language: resolver.context.language))
        if let path = layer.path, layer.live == nil {
            ArcTextView(layer: layer, path: path, value: value, scale: scale)
        } else {
            plain(value)
        }
    }

    @ViewBuilder private func plain(_ value: String) -> some View {
        let arabic = FontRegistry.containsArabic(value)
        content(value)
            // Arabic text set in a Latin family falls back to `arabic` one point larger (TEMPLATES.md).
            .font(FontRegistry.font(layer.font, size: (layer.font.size + (arabic && layer.font.family != "arabic" ? 1 : 0)) * scale,
                                    for: value))
            // Letter spacing breaks Arabic letter joining, so tracking applies to Latin text only.
            .tracking(arabic ? 0 : (layer.tracking ?? 0) * scale)
            .foregroundStyle(Color(hex: layer.color))
            .multilineTextAlignment(textAlignment)
            // Explicit line breaks ("09⏎41" in a pill) always get their lines; long lines shrink instead.
            .lineLimit(max(layer.maxLines ?? 1, value.components(separatedBy: "\n").count))
            // ADR-029: the renderer shrinks text to fit (to `minScale`, default half) instead of the model guessing widths.
            .minimumScaleFactor(min(max(layer.minScale ?? 0.5, 0.3), 1))
            .frame(maxWidth: fill.contains(.horizontal) ? .infinity : nil,
                   maxHeight: fill.contains(.vertical) ? .infinity : nil, alignment: frameAlignment)
            .accentable(layer.color, accented: accented)
    }

    @ViewBuilder private func content(_ value: String) -> some View {
        let now = resolver.context.date
        let target = layer.live?.target.flatMap(resolver.date)
        let frozen = resolver.context.freezesLiveText
        switch layer.live?.kind {
        case .time?:
            if #available(iOS 18, macOS 15, *), !frozen {
                Text(.currentDate, format: .dateTime.hour().minute())
            } else {
                Text(now, style: .time)
            }
        case .relative?:
            if let target {
                if frozen {
                    Text(verbatim: Self.frozen(from: now, to: target, locale: resolver.context.localeIdentifier))
                } else {
                    Text(target, style: .relative)
                }
            } else {
                Text(verbatim: BindingResolver.missing)
            }
        case .timer?:
            if let target {
                if frozen {
                    Text(verbatim: Self.frozen(from: now, to: target, locale: resolver.context.localeIdentifier))
                } else {
                    if target > now {
                        Text(timerInterval: now...target, countsDown: true)
                    } else if layer.live?.target == "{{timer.end}}" {
                        Text(verbatim: "0:00")
                    } else {
                        Text(target, style: .timer)
                    }
                }
            } else {
                Text(verbatim: BindingResolver.missing)
            }
        case nil:
            let raw = layer.value.resolved(language: resolver.context.language)
            if #available(iOS 18, macOS 15, *), !frozen, raw == "{{time.hh}}:{{time.mm}}" {
                Text(.currentDate, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute())
            } else if !frozen, raw == "{{timer.remaining}}", let end = resolver.context.data.timer?.end, end > now {
                Text(timerInterval: now...end, countsDown: true)
            } else if !frozen, raw == "{{media.elapsed}}", let playback = resolver.context.data.media, playback.playing,
                      playback.duration > 0 {
                let start = playback.at.addingTimeInterval(-playback.elapsed)
                Text(timerInterval: start...start.addingTimeInterval(playback.duration), countsDown: false)
            } else if layer.spans?.isEmpty == false {
                SpecText.spans(layer, resolver: resolver, scale: scale)
            } else {
                styled(value)
            }
        }
    }

    /// "2 months, 10 days" from `now` to `target`, as fixed text.
    static func frozen(from now: Date, to target: Date, locale: String) -> String {
        let formatter = DateComponentsFormatter()
        formatter.calendar = {
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = Locale(identifier: locale)
            return calendar
        }()
        formatter.allowedUnits = [.month, .day, .hour, .minute]
        formatter.maximumUnitCount = 2
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: min(now, target), to: max(now, target)).map(TimeWords.wholeDays) ?? BindingResolver.missing
    }

    /// Doto has no good degree sign, so in `dot` text "°" is drawn in the system font.
    private func styled(_ value: String) -> Text {
        guard FontRegistry.effectiveFamily(layer.font, for: value) == "dot", value.contains("°") else {
            return Text(verbatim: value)
        }
        let degree = Font.system(size: layer.font.size * scale * 0.8, weight: (layer.font.weight ?? .regular).swiftUI)
        return value.split(separator: "°", omittingEmptySubsequences: false).enumerated().reduce(Text(verbatim: "")) { text, part in
            let piece = Text(verbatim: String(part.element))
            return part.offset == 0 ? text + piece : text + Text(verbatim: "°").font(degree) + piece
        }
    }

    private var alignment: TextAlign {
        let align = layer.align ?? .leading
        guard mirrored else { return align }
        switch align {
        case .leading: return .trailing
        case .center: return .center
        case .trailing: return .leading
        }
    }

    private var textAlignment: TextAlignment {
        switch alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    private var frameAlignment: Alignment {
        switch alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

struct ImageLayerView: View {
    let layer: ImageLayer
    let image: CGImage?
    let scale: CGFloat
    var stand = StandIn.symbol("photo")
    @Environment(\.specAccented) private var accented

    enum StandIn: Equatable {
        case symbol(String)
        case letter(String)
    }

    var body: some View {
        picture
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(mask)
    }

    @ViewBuilder private var picture: some View {
        if let image, layer.source == "user_image" || Bindings.soleBinding(layer.source) != nil {
            Image(decorative: image, scale: 1)
                .resizable()
                .accentedPhoto(accented)
                .aspectRatio(contentMode: layer.fit == .fit ? .fit : .fill)
        } else {
            // No photo yet (or an asset that arrives with the template library): a neutral placeholder.
            GeometryReader { proxy in
                let side = min(proxy.size.width, proxy.size.height)
                ZStack {
                    Color.gray.opacity(0.25)
                    switch stand {
                    case .symbol("photo"):
                        Image(systemName: "photo").font(.system(size: 18 * scale)).foregroundStyle(.secondary)
                    case .symbol(let name):
                        Image(systemName: name).font(.system(size: side * 0.5, weight: .medium)).foregroundStyle(.primary)
                    case .letter(let letter):
                        Text(verbatim: letter).font(.system(size: side * 0.56, weight: .bold, design: .rounded)).foregroundStyle(.primary)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
    }

    private var mask: AnyShape {
        switch layer.mask ?? .rect {
        case .rect: AnyShape(Rectangle())
        case .roundedRect: AnyShape(RoundedRectangle(cornerRadius: (layer.cornerRadius ?? 16) * scale, style: .continuous))
        case .circle: AnyShape(Circle())
        }
    }
}

/// The letter a logo without a picture shows.
enum AppMonogram {
    /// "S" for `com.spotify.music` or `Spotify`; nil without a letter.
    static func letter(app: String?) -> String? {
        let parts = (app ?? "").split(separator: ".").map(String.init)
        let generic: Set<String> = ["com", "org", "net", "io", "co", "app", "me", "tv"]
        let name = parts.count > 1 ? parts.first { !generic.contains($0.lowercased()) } ?? parts.last : parts.first
        return name?.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() }
    }
}

struct ShapeLayerView: View {
    let layer: ShapeLayer
    let scale: CGFloat
    /// The resolved `sector` share (ADR-029).
    var progress: Double?
    @Environment(\.specAccented) private var accented

    var body: some View {
        let glass = layer.glass == true
        let fill = layer.fill ?? (glass ? "#FFFFFF26" : nil)
        ZStack {
            if layer.kind == .line {
                // A line is drawn with its stroke, else with its fill color as a stroke.
                let color = layer.stroke?.color ?? fill ?? "#FFFFFF"
                shape.stroke(Color(hex: color), style: StrokeStyle(lineWidth: CGFloat(layer.stroke?.width ?? 2) * scale, lineCap: .round,
                                                                   dash: (layer.stroke?.dash ?? []).map { $0 * scale }))
                    .accentable(color, accented: accented)
            } else if let gradient = layer.gradient {
                shape.fill(gradient.style(accented: accented))
            } else if let fill {
                // Accented mode: a faint panel in the accent tint, never a solid block (ADR-023).
                shape.fill(Accented.fill(fill, accented: accented))
                    .accentable(fill, accented: accented)
            }
            if glass && !accented {
                shape.fill(LinearGradient(colors: [Color.white.opacity(0.2), Color.white.opacity(0)],
                                          startPoint: .topLeading, endPoint: .center))
            }
            if layer.kind == .line {
                EmptyView()
            } else if let stroke = layer.stroke {
                shape.stroke(Color(hex: stroke.color), style: StrokeStyle(
                    lineWidth: stroke.width * scale,
                    dash: (stroke.dash ?? []).map { $0 * scale }
                ))
                .accentable(stroke.color, accented: accented)
            } else if glass {
                shape.stroke(Color.white.opacity(0.3), lineWidth: max(0.5, scale))
            } else if accented, let fill {
                shape.stroke(Color(hex: fill).opacity(Accented.outlineOpacity), lineWidth: max(0.5, scale))
                    .accentable(fill, accented: accented)
            }
        }
    }

    private var shape: AnyShape {
        switch layer.kind {
        case .rect: AnyShape(Rectangle())
        case .roundedRect: AnyShape(RoundedRectangle(cornerRadius: (layer.cornerRadius ?? 16) * scale, style: .continuous))
        case .circle: AnyShape(Circle())
        case .capsule: AnyShape(Capsule())
        default: AnyShape(SpecShape(layer: layer, scale: scale, progress: progress))
        }
    }
}

struct IconLayerView: View {
    let layer: IconLayer
    let resolver: BindingResolver
    let scale: CGFloat
    @Environment(\.specAccented) private var accented

    /// The level the number beside the icon shows; nil when it isn't known.
    private var batteryLevel: Double? { resolver.number("{{battery.level}}") }

    var body: some View {
        let raw = resolver.soleValue(layer.symbol)?.display ?? layer.symbol
        let symbol = IconRendering.resolve(raw, binding: layer.symbol, style: layer.style)
        Group {
            if symbol == "bluetooth" {
                // SF Symbols has no Bluetooth mark (ADR-029): drawn as a path.
                BluetoothGlyph().stroke(Color(hex: layer.color), style: StrokeStyle(lineWidth: layer.size * scale * 0.09, lineCap: .round,
                                                                                   lineJoin: .round))
                    .frame(width: layer.size * scale * 0.55, height: layer.size * scale)
            } else if Bindings.soleBinding(layer.symbol)?.trimmingCharacters(in: .whitespaces) == "battery.symbol", let level = batteryLevel {
                // The bolt means a connected charger, also on a full battery, as in the status bar (ADR-068).
                BatteryIcon(level: level, charging: resolver.isSatisfied("{{battery.plugged}}") || resolver.isSatisfied("{{battery.charging}}"), color: layer.color, style: layer.style,
                            size: layer.size * scale)
            } else if let symbol {
                StyledSymbol(name: symbol, color: layer.color, style: layer.style)
                    .font(.system(size: layer.size * scale))
            }
        }
        .accentable(layer.color, accented: accented)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Resolve supported symbols on the running OS. An unresolved binding is
/// never an SF Symbol name. Keep its layout space without inventing a state.
enum IconRendering {
    static func resolve(_ raw: String, binding: String, style: IconStyle? = nil) -> String? {
        if raw == "bluetooth" { return raw }
        if let symbol = symbol(Icons.styled(raw, style)) ?? symbol(raw) { return symbol }
        guard let name = Bindings.soleBinding(binding) else { return nil }
        switch name {
        case "media.symbol": return "music.note"
        case "volume.symbol": return "speaker"
        case "weather.symbol": return "cloud"
        default: return nil
        }
    }

    static func symbol(_ name: String) -> String? {
        guard Icons.isSymbolName(name), !name.hasPrefix("questionmark") else { return nil }
        var parts = name.split(separator: ".").map(String.init)
        while !parts.isEmpty {
            let candidate = parts.joined(separator: ".")
            if exists(candidate) { return candidate }
            parts.removeLast()
        }
        return nil
    }

    static func exists(_ name: String) -> Bool {
        #if canImport(UIKit)
        return UIImage(systemName: name) != nil
        #elseif canImport(AppKit)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        #else
        return false
        #endif
    }
}

/// The Bluetooth rune, in a 0.55 : 1 box.
struct BluetoothGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height) }
        var path = Path()
        path.move(to: p(0, 0.27))
        path.addLine(to: p(1, 0.73))
        path.addLine(to: p(0.5, 1))
        path.addLine(to: p(0.5, 0))
        path.addLine(to: p(1, 0.27))
        path.addLine(to: p(0, 0.73))
        return path
    }
}

struct RingView: View {
    let layer: RingLayer
    let progress: Double
    let scale: CGFloat
    @Environment(\.specAccented) private var accented

    var body: some View {
        let width = layer.lineWidth * scale
        let value = min(max(progress, 0), 1)
        // ADR-035: a gauge is an arc open at the bottom; the full ring starts at 12 o'clock.
        let sweep = min(max(layer.sweep ?? 360, 30), 360)
        let start = sweep >= 360 ? 0 : 180 + (360 - sweep) / 2
        ZStack {
            Circle()
                .trim(from: 0, to: sweep / 360)
                .stroke(Accented.fill(layer.trackColor ?? "#FFFFFF33", accented: accented),
                        style: StrokeStyle(lineWidth: width, lineCap: sweep >= 360 ? .butt : .round))
                .rotationEffect(.degrees(start - 90))
            Circle()
                .trim(from: 0, to: value * sweep / 360)
                .stroke(Color(hex: layer.color), style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(start - 90))
                .widgetAccentableIf(accented)
            if layer.ticks != nil || layer.needle != nil {
                GaugeMarks(ticks: layer.ticks ?? 0, start: start, sweep: sweep, value: value, inset: width,
                           tickColor: Color(hex: layer.trackColor ?? "#FFFFFF66").opacity(1), needle: layer.needle.map { Color(hex: $0) },
                           scale: scale)
                    .widgetAccentableIf(accented)
            }
        }
        .padding(width / 2)
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// ADR-035: ticks inside a gauge's arc and a needle to the value (angles clockwise from 12 o'clock).
struct GaugeMarks: View {
    let ticks: Int
    let start: Double
    let sweep: Double
    let value: Double
    let inset: CGFloat
    let tickColor: Color
    let needle: Color?
    let scale: CGFloat

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - inset / 2
            func point(_ degrees: Double, _ share: CGFloat) -> CGPoint {
                let radians = degrees * .pi / 180
                return CGPoint(x: center.x + CGFloat(sin(radians)) * radius * share, y: center.y - CGFloat(cos(radians)) * radius * share)
            }
            if ticks >= 2 {
                let steps = sweep >= 360 ? ticks : ticks - 1
                for index in 0..<ticks {
                    let angle = start + sweep * Double(index) / Double(steps)
                    var path = Path()
                    path.move(to: point(angle, 0.78))
                    path.addLine(to: point(angle, 0.9))
                    context.stroke(path, with: .color(tickColor), style: StrokeStyle(lineWidth: max(1, 1.5 * scale), lineCap: .round))
                }
            }
            if let needle {
                var path = Path()
                path.move(to: center)
                path.addLine(to: point(start + sweep * value, 0.82))
                context.stroke(path, with: .color(needle), style: StrokeStyle(lineWidth: max(1.5, 2.5 * scale), lineCap: .round))
                let hub = max(3, 4 * scale)
                context.fill(Path(ellipseIn: CGRect(x: center.x - hub, y: center.y - hub, width: hub * 2, height: hub * 2)), with: .color(needle))
            }
        }
    }
}

/// Invisible tap area (brief §4.4). The widget extension can supply its own control per action
/// (`specActionButton`: interactive AppIntent buttons for counter and stopwatch, ADR-016);
/// everything else is a link that opens the app, which performs the action (e.g. runs a Shortcut).
struct ButtonLayerView: View {
    let layer: ButtonLayer
    let resolver: BindingResolver
    @Environment(\.specActionButton) private var custom

    var body: some View {
        control.accessibilityLabel(Text(verbatim: spoken))
    }

    /// The design's own words, else what the action is called in the app.
    private var spoken: String {
        let language = resolver.context.language
        if let label = layer.label { return resolver.render(label.resolved(language: language)) }
        return Capabilities.action(layer.action.rawValue)?.title.resolved(language: language) ?? ""
    }

    @ViewBuilder private var control: some View {
        if let custom, let button = custom(layer.action, resolver.argument(of: layer)) {
            button
        } else if let name = ShortcutLinks.fallback(action: layer.action.rawValue, argument: layer.arg.map(resolver.render)),
                  // Paused from the dashboard (ADR-053): the tap opens the app, which says so.
                  RemoteControls.current().isOn(.shortcuts),
                  let destination = TileSetupState.load().destination(for: name) {
            Link(destination: destination) { Color.clear.contentShape(Rectangle()) }
        } else if let url = actionURL {
            Link(destination: url) {
                Color.clear.contentShape(Rectangle())
            }
        } else {
            Color.clear
        }
    }

    var actionURL: URL? { WidgetTap.link(for: layer, resolver: resolver) }
}

/// Builds the control for a button action, or nil to use the default link (ADR-016).
public typealias SpecActionButton = (ButtonLayer.Action, String?) -> AnyView?

private struct SpecActionButtonKey: EnvironmentKey {
    static let defaultValue: SpecActionButton? = nil
}

extension EnvironmentValues {
    /// Set by the widget extension to make counter and stopwatch buttons interactive.
    public var specActionButton: SpecActionButton? {
        get { self[SpecActionButtonKey.self] }
        set { self[SpecActionButtonKey.self] = newValue }
    }
}
