import ActivityKit
import SwiftUI
import WidgetKit
import WidgetKitCore

/// ADR-031: the Live Activity on the Lock Screen and in the Dynamic Island. Every value is fixed
/// when the app starts it; `Text(timerInterval:)` and `ProgressView(timerInterval:)` count on
/// their own, so it needs no updates, push or App Group.
struct StudioLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StudioActivityAttributes.self) { context in
            StudioActivityLockView(state: context.state, language: context.attributes.language)
                .activityBackgroundTint(Color(white: 0.055))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            let accent = Color(hex: state.accent)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: state.kind.symbol)
                        .font(.title2)
                        .foregroundStyle(accent)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    StudioActivityClock(state: state)
                        .font(.title2.monospacedDigit().weight(.semibold))
                        .frame(maxWidth: 110, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(verbatim: state.title)
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if state.kind.countsDown {
                        ProgressView(timerInterval: state.interval, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                            .tint(accent)
                    }
                }
            } compactLeading: {
                Image(systemName: state.kind.symbol)
                    .foregroundStyle(accent)
            } compactTrailing: {
                StudioActivityClock(state: state)
                    .font(.caption.monospacedDigit())
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: state.kind.symbol)
                    .foregroundStyle(accent)
            }
            .widgetURL(URL(string: "widgetstudio://activity"))
        }
    }
}

/// The time left (or passed), counted by the system.
struct StudioActivityClock: View {
    let state: StudioActivityState

    var body: some View {
        Text(timerInterval: state.interval, countsDown: state.kind.countsDown)
            .multilineTextAlignment(.trailing)
            .environment(\.locale, Locale(identifier: "en_US_POSIX"))
    }
}

struct StudioActivityLockView: View {
    let state: StudioActivityState
    let language: String

    var body: some View {
        let accent = Color(hex: state.accent)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: state.kind.symbol)
                    .font(.title3)
                    .foregroundStyle(accent)
                Text(verbatim: state.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 8)
                StudioActivityClock(state: state)
                    .font(.system(size: 30, weight: .bold).monospacedDigit())
                    .frame(maxWidth: 150, alignment: .trailing)
            }
            if state.kind.countsDown {
                ProgressView(timerInterval: state.interval, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                    .tint(accent)
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .environment(\.layoutDirection, language.hasPrefix("ar") ? .rightToLeft : .leftToRight)
    }
}
