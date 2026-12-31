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
    /// "Try it" (ADR-062): these values instead of the saved ones, and buttons that can be pressed.
    struct Trial {
        var states: WidgetStates
        var scope: String
        var date: (Date) -> Date
        var tap: (String) -> Void
    }
    var trial: Trial?
    /// What VoiceOver says for the picture, when it isn't the design's name. Not set from outside: there it would also name the
    /// buttons of a trial.
    struct Spoken {
        var label: Text
        var hint: Text
        var identifier: String
    }
    var spoken: Spoken?
    /// Example data and no network: designs that aren't the user's yet (ADR-048).
    var sample = false

    private func context(at now: Date) -> RenderContext {
        let date = trial?.date(now) ?? now
        var context = design.renderContext(date: date, language: language, data: sample ? .sample(now: date) : live.snapshot(now: date), image: image,
                                           defaultClock: live.settings.clockFormat)
        if !sample { context.mediaArtwork = live.inputs.device.artwork }
        context.forcedStates = forced
        context.overrides = overrides
        return trial.map { context.trying($0.states, scope: $0.scope) } ?? context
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
        .accessibilityLabel(spoken?.label ?? Text(verbatim: design.name))
        .accessibilityAddTraits(.isImage)
        .modifier(SpokenDetails(spoken: spoken))
        .overlay {
            if let trial, !drawn.family.isLockScreen { buttons(of: drawn, trial) }
        }
    }

    /// The widget's own tap areas, over the picture of it. Left to right like the canvas; the frames are mirrored already.
    private func buttons(of drawn: WidgetSpec, _ trial: Trial) -> some View {
        TimelineView(.everyMinute) { timeline in
            GeometryReader { proxy in
                let scale = proxy.size.width / drawn.family.canvas.width
                ForEach(StateEditing.tapAreas(in: drawn, context: context(at: timeline.date))) { area in
                    Button { trial.tap(area.run) } label: { Color.white.opacity(0.001) }
                        .buttonStyle(TrialTapStyle())
                        .frame(width: area.frame.w * scale, height: area.frame.h * scale)
                        .position(x: (area.frame.x + area.frame.w / 2) * scale, y: (area.frame.y + area.frame.h / 2) * scale)
                        .accessibilityLabel(Text(verbatim: area.label))
                        .accessibilityIdentifier("ax.preview.tap.\(area.id)")
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

private struct SpokenDetails: ViewModifier {
    let spoken: DesignPreview.Spoken?

    func body(content: Content) -> some View {
        if let spoken {
            content.accessibilityHint(spoken.hint).accessibilityIdentifier(spoken.identifier)
        } else {
            content
        }
    }
}

/// A light flash where the finger is, so a press on the preview is seen.
private struct TrialTapStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .overlay { RoundedRectangle(cornerRadius: 12).fill(.white.opacity(configuration.isPressed ? 0.25 : 0)) }
    }
}
