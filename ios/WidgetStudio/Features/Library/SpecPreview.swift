import SwiftUI
import WidgetKitCore

/// A spec rendered like a home screen widget: widget proportions for `family` (the spec's own
/// size by default), rounded corners, ticking every minute, with the app's real data (M4); the
/// M1 test designs pass `sample: true`. Taps pass through, so preview buttons never fire inside
/// the app.
struct SpecPreview: View {
    @Environment(LiveDataModel.self) private var live
    let spec: WidgetSpec
    let language: String
    var family: SpecFamily?
    var theme: SpecTheme?
    var sample = false

    var body: some View {
        // ADR-037: the layout for this size when the spec has one.
        let drawn = spec.layout(for: family ?? spec.family)
        let canvas = (family ?? spec.family).canvas
        TimelineView(.everyMinute) { timeline in
            let context = Self.context(
                date: timeline.date, language: language, theme: theme,
                data: sample ? .sample(now: timeline.date) : live.snapshot(now: timeline.date),
                uses24Hour: sample ? nil : live.settings.clockFormat.uses24Hour()
            ).with(artwork: sample ? nil : live.inputs.device.artwork)
            if drawn.family == .inline {
                InlineSpecView(spec: drawn, context: context).lineLimit(1).minimumScaleFactor(0.6)
            } else {
                SpecView(spec: drawn, context: context, drawsBackground: !drawn.family.isLockScreen)
                    .background(drawn.family.isLockScreen ? Color.black : Color.clear)
            }
        }
        .aspectRatio(canvas.width / canvas.height, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: drawn.family == .circular ? 1000 : drawn.family == .inline ? 0 : 22, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        .allowsHitTesting(false)
        // One accessibility element per preview, read as the template name (and findable in UI tests).
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spec.name.resolved(language: language)))
        .accessibilityAddTraits(.isImage)
    }

    static func context(date: Date, language: String, theme: SpecTheme?, data: DataSnapshot, uses24Hour: Bool?) -> RenderContext {
        var context = RenderContext(date: date, language: language, data: data)
        context.theme = theme
        context.uses24Hour = uses24Hour
        return context
    }
}
