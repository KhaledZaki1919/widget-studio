import SwiftUI
import WidgetKitCore

/// A saved (or edited) design rendered like its widget: the design's field values, theme,
/// colors and photo, at widget proportions, ticking every minute. Taps pass through.
struct DesignPreview: View {
    @Environment(LiveDataModel.self) private var live
    let design: SavedDesign
    let image: CGImage?
    let language: String
    /// The States panel's preview (ADR-028).
    var forced: [String: String] = [:]
    var overrides: [String: String] = [:]
    /// The widget size to show; its own layout when the design has one (ADR-037).
    var family: SpecFamily?
    /// Example data and no network: designs that aren't the user's yet (ADR-048).
    var sample = false

    private func context(at date: Date) -> RenderContext {
        var context = design.renderContext(date: date, language: language, data: sample ? .sample(now: date) : live.snapshot(now: date), image: image,
                                           defaultClock: live.settings.clockFormat)
        if !sample { context.mediaArtwork = live.inputs.device.artwork }
        context.forcedStates = forced
        context.overrides = overrides
        return context
    }

    var body: some View {
        let drawn = design.spec.layout(for: family ?? design.spec.family)
        let canvas = (family ?? design.spec.family).canvas
        TimelineView(.everyMinute) { timeline in
            if drawn.family == .inline {
                InlineSpecView(spec: drawn, context: context(at: timeline.date)).lineLimit(1).minimumScaleFactor(0.6)
            } else {
                SpecView(spec: drawn, context: context(at: timeline.date), drawsBackground: !drawn.family.isLockScreen)
                    .background(drawn.family.isLockScreen ? Color.black : Color.clear)
            }
        }
        .aspectRatio(canvas.width / canvas.height, contentMode: .fit)
        // ADR-034: prices and custom data the design reads.
        .task(id: FeedData.urls(in: design.spec, fieldValues: design.fieldValues) + MarketData.tickers(in: design.spec, fieldValues: design.fieldValues)) {
            if !sample { await live.loadExtras(for: design.spec, fieldValues: design.fieldValues) }
        }
        .clipShape(RoundedRectangle(cornerRadius: drawn.family == .circular ? 1000 : drawn.family == .inline ? 0 : 22, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: design.name))
        .accessibilityAddTraits(.isImage)
    }
}
