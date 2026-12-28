import ActivityKit
import SwiftUI
import WidgetKitCore

/// Settings → Live Activity (ADR-031): starts a timer, a countdown, a stopwatch or the next
/// prayer on the Lock Screen and in the Dynamic Island. Every value is fixed at start, so the
/// activity needs no App Group or push.
struct LiveActivityView: View {
    @Environment(LiveDataModel.self) private var live
    @State private var kind: StudioActivityKind = .timer
    @State private var minutes = 25
    @State private var target = Date.now.addingTimeInterval(3600)
    @State private var title = ""
    @State private var running: [Activity<StudioActivityAttributes>] = []
    @State private var error: String?
    private let language = RenderContext.preferredLanguage

    var body: some View {
        Form {
            if !ActivityAuthorizationInfo().areActivitiesEnabled {
                Section {
                    Label("live.disabled", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
            }
            if !RemoteModel.shared.controls.isOn(.liveActivity) {
                Section { Label { Text(verbatim: RemoteModel.shared.controls.pausedText(.liveActivity)) } icon: { Image(systemName: "pause.circle") } }
            }
            Section {
                Picker("live.kind", selection: $kind) {
                    Text("live.kind.timer").tag(StudioActivityKind.timer)
                    Text("live.kind.countdown").tag(StudioActivityKind.countdown)
                    Text("live.kind.stopwatch").tag(StudioActivityKind.stopwatch)
                    Text("live.kind.prayer").tag(StudioActivityKind.prayer)
                }
                .accessibilityIdentifier("ax.live.kind")
                switch kind {
                case .timer:
                    Stepper(value: $minutes, in: 1...480) {
                        LabeledContent("live.minutes", value: "\(minutes)")
                    }
                    .accessibilityIdentifier("ax.live.minutes")
                case .countdown:
                    DatePicker("live.until", selection: $target, in: Date.now...)
                        .accessibilityIdentifier("ax.live.until")
                case .stopwatch:
                    EmptyView()
                case .prayer:
                    if let prayer = live.snapshot(now: .now).prayer {
                        LabeledContent("live.prayer.next", value: prayer.nextName.resolved(language: language))
                    } else {
                        Text("live.prayer.none").foregroundStyle(.secondary)
                    }
                }
                TextField("live.title", text: $title)
                    .accessibilityIdentifier("ax.live.title")
                Button("live.start", action: start)
                    .disabled(!RemoteModel.shared.controls.isOn(.liveActivity) || kind == .prayer && live.snapshot(now: .now).prayer == nil)
                    .accessibilityIdentifier("ax.live.start")
            } footer: {
                Text("live.footer")
            }
            if let error {
                Section { Text(verbatim: error).foregroundStyle(.red) }
            }
            if !running.isEmpty {
                Section("live.running") {
                    ForEach(running, id: \.id) { activity in
                        HStack {
                            Label { Text(verbatim: activity.content.state.title) } icon: { Image(systemName: activity.content.state.kind.symbol) }
                            Spacer()
                            Text(timerInterval: activity.content.state.interval, countsDown: activity.content.state.kind.countsDown)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button("live.stopAll", role: .destructive, action: stopAll)
                        .accessibilityIdentifier("ax.live.stopAll")
                }
            }
        }
        .navigationTitle("live.title.screen")
        .onAppear(perform: reload)
    }

    private func reload() {
        running = Activity<StudioActivityAttributes>.activities.filter { $0.activityState == .active }
    }

    private func start() {
        error = nil
        let now = Date.now
        let state: StudioActivityState
        switch kind {
        case .timer:
            state = .timer(minutes: minutes, title: name(default: language == "ar" ? "مؤقت" : "Timer"), now: now)
        case .countdown:
            state = StudioActivityState(kind: .countdown, title: name(default: language == "ar" ? "عد تنازلي" : "Countdown"), start: now, end: target)
        case .stopwatch:
            state = StudioActivityState(kind: .stopwatch, title: name(default: language == "ar" ? "ساعة إيقاف" : "Stopwatch"), start: now, end: nil)
        case .prayer:
            guard let prayer = live.snapshot(now: now).prayer else { return }
            state = StudioActivityState(kind: .prayer, title: name(default: prayer.nextName.resolved(language: language)), start: now, end: prayer.nextTime)
        }
        do {
            _ = try Activity.request(attributes: StudioActivityAttributes(language: language),
                                     content: ActivityContent(state: state, staleDate: state.staleDate))
            reload()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func name(default fallback: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    private func stopAll() {
        let activities = running
        Task {
            for activity in activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            reload()
        }
    }
}
