import os
import SwiftUI
import WidgetKit
import WidgetKitCore

// Template widgets (ADR-013): one StaticConfiguration widget per template, in the template's
// own size. The owner's M2 device test showed StaticConfiguration rendering a template on the
// Fast Store install while every AppIntentConfiguration widget stayed gray, even in the gallery.
// The user picks a template by swiping the widget gallery, which previews each real design.
// Each step is written to `WidgetLog` (shown by the large check widget), and anything that goes
// wrong shows a plain error text.

struct TemplateWidget<ID: TemplateIdentity>: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WidgetStudio.\(ID.id)", provider: TemplateProvider(templateID: ID.id)) {
            TemplateWidgetView(entry: $0)
        }
        .configurationDisplayName(Self.name)
        .description(Self.summary)
        .supportedFamilies(Self.families)
        .contentMarginsDisabled()
    }

    private static var spec: WidgetSpec? { TemplateLibrary.template(id: ID.id) }

    static var name: String {
        spec?.name.resolved(language: RenderContext.preferredLanguage) ?? ID.id
    }

    /// "Weather · Widget Studio".
    static var summary: String {
        [spec?.category?.title.resolved(language: RenderContext.preferredLanguage), "Widget Studio"]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    /// ADR-037: every size the template has a layout for, so one gallery entry offers small, medium
    /// and large, each drawn with its own layout (nothing is stretched). ADR-030: a large layout also
    /// fills iOS 27's 4 × 6 widget, scaled and centered.
    static var families: [WidgetFamily] {
        guard let spec else { return [.systemSmall] }
        var result: [WidgetFamily] = []
        for size in spec.layoutFamilies {
            switch size {
            case .large: result += [.systemLarge] + WidgetFamily.extraLargePortrait
            case .xlarge: result += WidgetFamily.extraLargePortrait.isEmpty ? [.systemLarge] : WidgetFamily.extraLargePortrait
            default: result.append(WidgetFamily(size))
            }
        }
        var seen = Set<WidgetFamily>()
        return result.filter { seen.insert($0).inserted }
    }
}

// MARK: Bundles per category (a widget bundle block takes at most 10 widgets)

struct TimeTemplateWidgets: WidgetBundle {
    var body: some Widget {
        TemplateWidget<TemplateIDs.ClockAnalog>()
        TemplateWidget<TemplateIDs.ClockDotAnalog>()
        TemplateWidget<TemplateIDs.ClockDigital>()
        TemplateWidget<TemplateIDs.DateBig>()
        TemplateWidget<TemplateIDs.DateDayZone>()
        TemplateWidget<TemplateIDs.YearDots>()
        TemplateWidget<TemplateIDs.MoonPhase>()
        TemplateWidget<TemplateIDs.DayTimeline>()
    }
}

struct WeatherTemplateWidgets: WidgetBundle {
    var body: some Widget {
        TemplateWidget<TemplateIDs.WeatherHiLo>()
        TemplateWidget<TemplateIDs.WeatherTemp>()
        TemplateWidget<TemplateIDs.WeatherForecast>()
        TemplateWidget<TemplateIDs.WeatherArt>()
        TemplateWidget<TemplateIDs.LocationCoords>()
    }
}

struct HealthTemplateWidgets: WidgetBundle {
    var body: some Widget {
        TemplateWidget<TemplateIDs.StepsStreak>()
        TemplateWidget<TemplateIDs.StepsMonth>()
        TemplateWidget<TemplateIDs.SleepWeek>()
    }
}

struct PrayerTemplateWidgets: WidgetBundle {
    var body: some Widget {
        TemplateWidget<TemplateIDs.PrayerNext>()
        TemplateWidget<TemplateIDs.PrayerDay>()
        TemplateWidget<TemplateIDs.Qibla>()
    }
}

struct CountdownTemplateWidgets: WidgetBundle {
    var body: some Widget {
        TemplateWidget<TemplateIDs.FocusToday>()
        TemplateWidget<TemplateIDs.CountdownRed>()
        TemplateWidget<TemplateIDs.CountdownTrip>()
        TemplateWidget<TemplateIDs.Stopwatch>()
    }
}

struct PhotoTemplateWidgets: WidgetBundle {
    var body: some Widget {
        TemplateWidget<TemplateIDs.PhotoSquare>()
        TemplateWidget<TemplateIDs.PhotoCircle>()
        TemplateWidget<TemplateIDs.PhotoHalftone>()
        TemplateWidget<TemplateIDs.MusicCard>()
    }
}

struct TilesTemplateWidgets: WidgetBundle {
    var body: some Widget {
        TemplateWidget<TemplateIDs.TilesPills2>()
        TemplateWidget<TemplateIDs.TilesPills4>()
        TemplateWidget<TemplateIDs.TilesRound>()
        TemplateWidget<TemplateIDs.TilesHero>()
        TemplateWidget<TemplateIDs.MediaPlayer>()
        TemplateWidget<TemplateIDs.ControlCenter>()
        TemplateWidget<TemplateIDs.BatteryMood>()
        TemplateWidget<TemplateIDs.BatteryGauge>()
    }
}

struct CounterTemplateWidgets: WidgetBundle {
    var body: some Widget {
        TemplateWidget<TemplateIDs.CounterTasbeeh>()
        TemplateWidget<TemplateIDs.TimerFocus>()
        TemplateWidget<TemplateIDs.TasksSmall>()
    }
}

/// ADR-034: values from links, headlines, exchange rates.
struct DataTemplateWidgets: WidgetBundle {
    var body: some Widget {
        TemplateWidget<TemplateIDs.DataFx>()
    }
}

/// ADR-031: Lock Screen widgets, drawn by the same spec renderer in the system's one tint.
struct LockTemplateWidgets: WidgetBundle {
    var body: some Widget {
        #if WS_DEVELOPER
        CircularPickWidget()
        RectangularPickWidget()
        InlinePickWidget()
        #else
        CircularMyWidget()
        RectangularMyWidget()
        InlineMyWidget()
        ExtraLockTemplates().body
        #endif
        TemplateWidget<TemplateIDs.LockRing>()
        TemplateWidget<TemplateIDs.LockClock>()
        TemplateWidget<TemplateIDs.LockPrayer>()
        TemplateWidget<TemplateIDs.LockDate>()
    }
}

#if !WS_DEVELOPER
struct ExtraLockTemplates: WidgetBundle {
    var body: some Widget {
        TemplateWidget<TemplateIDs.LockSteps>()
        TemplateWidget<TemplateIDs.LockWeather>()
        TemplateWidget<TemplateIDs.LockReminder>()
        TemplateWidget<TemplateIDs.LockCountdown>()
        TemplateWidget<TemplateIDs.LockText>()
        TemplateWidget<TemplateIDs.LockMusic>()
    }
}
#endif

// MARK: Timeline

struct TemplateEntry: TimelineEntry {
    let date: Date
    let templateID: String
    let spec: WidgetSpec?
    /// Why nothing can be drawn; shown as plain text instead of a gray widget (ADR-012).
    let problem: String?
    /// Real data for this timeline (ADR-016).
    var inputs = LiveInputs()
    /// A needed source with nothing real to show: the widget says so instead of showing numbers.
    var gap: DataGap?
    /// Widget gallery previews show the design with sample data (no fixes or downloads there).
    var sample = false
}

struct TemplateProvider: TimelineProvider {
    let templateID: String

    /// Without numbers (ADR-068): iOS covers the texts of a placeholder but not rings and pictures, so the sample's 87% stood
    /// on the home screen until the first timeline came.
    func placeholder(in context: Context) -> TemplateEntry {
        entry(date: .now, family: context.family)
    }

    func getSnapshot(in context: Context, completion: @escaping (TemplateEntry) -> Void) {
        var entry = entry(date: .now, family: context.family)
        if context.isPreview {
            entry.sample = true
        } else if let spec = entry.spec {
            Task { [entry] in
                var snapshot = entry
                snapshot.inputs = await WidgetData.cachedInputs(for: spec)
                snapshot.gap = LiveData.gap(for: spec, snapshot.inputs)
                completion(snapshot)
            }
            return
        }
        WidgetLog.add("snapshot \(templateID) preview=\(context.isPreview) \(entry.gap.map { "gap \($0.rawValue)" } ?? "ok")")
        completion(entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TemplateEntry>) -> Void) {
        Task {
            let start = Date.now
            let first = entry(date: start, family: context.family)
            guard let spec = first.spec else {
                completion(Timeline(entries: [first], policy: .never))
                return
            }
            let kind = "WidgetStudio." + templateID
            let wanted = WidgetData.Wanted(spec: spec)
            let (inputs, pace) = await WidgetData.timeline(wanted, kind: kind, now: start)
            let gap = LiveData.gap(for: spec, inputs)
            let (dates, reload) = LiveSchedule.make(for: spec, inputs: inputs, answering: pace == .answering, now: start)
            let entries = dates.map {
                TemplateEntry(date: $0, templateID: templateID, spec: spec, problem: nil, inputs: inputs, gap: gap)
            }
            WidgetLog.add("timeline \(templateID) \(entries.count) entries \(gap.map { "gap \($0.rawValue)" } ?? "ok") "
                + "\(WidgetLog.elapsed(since: start))ms \(Self.memory())")
            completion(Timeline(entries: entries, policy: .after(reload)))
            // After the answer: nothing here holds it up.
            LiveSchedule.finished(kind: kind, item: "template:" + templateID, wanted: wanted, entries: dates.count, next: reload, now: start)
        }
    }

    /// Loads only this template, in the layout for the widget's size (ADR-037); failures become `problem`.
    func entry(date: Date, family: WidgetFamily) -> TemplateEntry {
        switch TemplateLibrary.load(id: templateID) {
        case .success where RemoteControls.current().isDisabled(templateID):
            return TemplateEntry(date: date, templateID: templateID, spec: nil, problem: PausedTemplate.message)
        case .success(let spec):
            let layout = SpecFamily(family).map { spec.layout(for: $0) } ?? spec.layout(for: spec.family)
            return TemplateEntry(date: date, templateID: templateID, spec: layout, problem: nil)
        case .failure(let issues):
            return TemplateEntry(date: date, templateID: templateID, spec: nil, problem: issues.description)
        }
    }

    /// "free 23.4 MB" (the extension's remaining memory budget).
    static func memory() -> String {
        String(format: "free %.1f MB", Double(os_proc_available_memory()) / 1_048_576)
    }
}

/// A template the dashboard switched off (ADR-053): a sentence instead of a drawing that may fail.
enum PausedTemplate {
    static var message: String {
        RenderContext.preferredLanguage.hasPrefix("ar")
            ? "هذا القالب متوقف مؤقتًا. تصاميمك المحفوظة كما هي."
            : "This template is paused for now. Your saved designs are unchanged."
    }
}

/// Entry dates and the next reload for a spec with live data: the spec's own refresh, at most an
/// hour for data, and right after the next prayer when it shows prayers.
enum LiveSchedule {
    static func make(for spec: WidgetSpec, inputs: LiveInputs, mode: RefreshMode = .smart, answering: Bool = false, now: Date) -> (dates: [Date], reload: Date) {
        let schedule = SpecTimeline.plan(for: spec, from: now, answering: answering)
        let groups = DataRequirements.groups(for: spec)
        var reload = RefreshEngine.deadline(for: spec, now: now, planned: schedule.reloadAfter, mode: mode)
        if groups.contains(.prayer), let next = LiveData.snapshot(inputs, now: now).prayer?.nextTime {
            reload = min(reload, next.addingTimeInterval(60))
        }
        // ADR-051: something was still loading; come back for it.
        if inputs.isLate { reload = min(reload, now.addingTimeInterval(180)) }
        // ADR-030: entries at the moments data is known to change (midnight, prayers, events, the timer's end),
        // so they show on time without spending a reload.
        // ADR-049: entries go on after the reload date. They used to stop there, so whenever iOS came late (it often
        // does for the 15-minute reloads of battery designs) the clock stood still and the date missed midnight.
        let boundaries = TimelineBoundaries.dates(for: spec, data: LiveData.snapshot(inputs, now: now), now: now,
                                                  until: max(reload, now.addingTimeInterval(86400)))
        return (Array(Set(schedule.dates + boundaries)).sorted(), reload)
    }

    /// What is written down about a timeline once iOS has it: which widget reads what, how long a tap waited, the reload log.
    static func finished(kind: String, item: String, wanted: WidgetData.Wanted, entries: Int, next: Date, now: Date) {
        TapTrace.answered(kind)
        WidgetIndex.record(kind: kind, item: item, scope: wanted.scope ?? "", sources: wanted.groups, now: now)
        ReloadLog.record(kind: kind, reason: "timeline", entries: entries, next: next, now: now)
    }
}

// MARK: View

/// Draws the template with live data through the package view the tests also render
/// (`SpecWidgetContent`), a data gap or a problem as plain text. Counter and stopwatch buttons
/// are interactive (ADR-016).
struct TemplateWidgetView: View {
    let entry: TemplateEntry

    var body: some View {
        if let problem = entry.problem {
            WidgetProblemView(title: entry.templateID, message: problem)
        } else if let gap = entry.gap, !entry.sample {
            DataGapView(gap: gap, title: entry.spec?.name.resolved(language: RenderContext.preferredLanguage) ?? entry.templateID)
        } else {
            SpecWidgetContent(spec: entry.spec, context: context)
                .environment(\.specActionButton, WidgetActionButtons.make("WidgetStudio." + entry.templateID))
                .freshness(entry.inputs, family: entry.spec?.family)
        }
    }

    /// Real data (or the gallery sample) with the 12/24-hour clock from the settings (ADR-017).
    private var context: RenderContext {
        var context = RenderContext(
            date: entry.date, language: RenderContext.preferredLanguage,
            data: entry.sample ? .sample(now: entry.date) : LiveData.snapshot(entry.inputs, now: entry.date)
        )
        context.uses24Hour = entry.inputs.settings.clockFormat.uses24Hour()
        context.mediaArtwork = entry.inputs.device.artwork
        return context
    }
}

/// Why a template has no real data yet, in the app's language (never fake numbers, ADR-016).
struct DataGapView: View {
    @Environment(\.widgetFamily) private var family
    let gap: DataGap
    let title: String

    var body: some View {
        if SpecFamily(family)?.isLockScreen == true {
            Image(systemName: icon)
                .accessibilityLabel(Text(message))
                .widgetURL(URL(string: "widgetstudio://settings"))
                .containerBackground(for: .widget) { Color.clear }
        } else {
            homeMessage
        }
    }

    private var homeMessage: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Color(hex: "#E2231A"))
            Text(verbatim: title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            Text(message)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .containerBackground(Color(white: 0.055), for: .widget)
        .widgetURL(URL(string: "widgetstudio://settings"))
    }

    private var icon: String {
        switch gap {
        case .noLocation: "location.slash"
        case .noWeather: "cloud"
        case .noHealth: "heart.text.square"
        case .noBattery: "battery.0"
        case .noTasks: "checklist"
        case .paused: "pause.circle"
        }
    }

    private var message: LocalizedStringKey {
        switch gap {
        case .noLocation: "widget.gap.noLocation"
        case .noWeather: "widget.gap.noWeather"
        case .noHealth: "widget.gap.noHealth"
        case .noBattery: "widget.gap.noBattery"
        case .noTasks: "widget.gap.noTasks"
        case .paused: "widget.gap.paused"
        }
    }
}

/// Plain text in system fonts: renders even when a template can't.
struct WidgetProblemView: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text("widget.problem.title")
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.yellow)
            Text(verbatim: title)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
            Text(verbatim: message)
                .font(.system(size: 10))
                .minimumScaleFactor(0.6)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .containerBackground(Color(white: 0.1), for: .widget)
        .environment(\.layoutDirection, .leftToRight)
    }
}

extension View {
    func freshness(_ inputs: LiveInputs, family: SpecFamily?) -> some View {
        overlay(alignment: .bottomTrailing) {
            if let date = inputs.fallbackDate ?? (inputs.device.batteryCached ? inputs.device.battery?.levelMeasured : nil),
               family?.isLockScreen != true {
                HStack(spacing: 3) {
                    Image(systemName: "clock.arrow.circlepath")
                    Text(date, style: .relative)
                }
                .font(.caption2)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .foregroundStyle(.white)
                .background(.black.opacity(0.8), in: Capsule())
                .padding(6)
                .allowsHitTesting(false)
            }
        }
    }
}
