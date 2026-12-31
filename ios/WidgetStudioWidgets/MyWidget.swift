import SwiftUI
import WidgetKit
import WidgetKitCore

// Store mode (ADR-014): one "My widget" per size, StaticConfiguration (the path that renders on
// Fast Store installs, ADR-013). It shows the most recently saved design that fits the size,
// read from SharedStore. Without an App Group the extension can't see the app's designs, so it
// says so in plain text instead of staying gray.

struct CircularMyWidget: Widget {
    var body: some WidgetConfiguration {
        MyWidgetConfiguration.make(kind: "WidgetStudio.my.circular", size: .circular)
    }
}

struct RectangularMyWidget: Widget {
    var body: some WidgetConfiguration {
        MyWidgetConfiguration.make(kind: "WidgetStudio.my.rectangular", size: .rectangular)
    }
}

struct InlineMyWidget: Widget {
    var body: some WidgetConfiguration {
        MyWidgetConfiguration.make(kind: "WidgetStudio.my.inline", size: .inline)
    }
}

struct SmallMyWidget: Widget {
    var body: some WidgetConfiguration {
        MyWidgetConfiguration.make(kind: "WidgetStudio.my.small", size: .small)
    }
}

struct MediumMyWidget: Widget {
    var body: some WidgetConfiguration {
        MyWidgetConfiguration.make(kind: "WidgetStudio.my.medium", size: .medium)
    }
}

struct LargeMyWidget: Widget {
    var body: some WidgetConfiguration {
        MyWidgetConfiguration.make(kind: "WidgetStudio.my.large", size: .large)
    }
}

#if WS_XL27
/// ADR-030: the 4 × 6 portrait size of iOS 27 (built with Xcode 27 only; on older iOS it falls back to large).
struct ExtraLargeMyWidget: Widget {
    var body: some WidgetConfiguration {
        MyWidgetConfiguration.make(kind: "WidgetStudio.my.xlarge", size: .xlarge)
    }
}
#endif

struct MyWidgets: WidgetBundle {
    var body: some Widget {
        SmallMyWidget()
        MediumMyWidget()
        LargeMyWidget()
        #if WS_XL27
        ExtraLargeMyWidget()
        #endif
    }
}

enum MyWidgetConfiguration {
    static func make(kind: String, size: SpecFamily) -> some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MyWidgetProvider(size: size)) { MyWidgetView(entry: $0) }
            .configurationDisplayName("widget.mywidget.name")
            .description("widget.mywidget.description")
            .supportedFamilies([WidgetFamily(size)])
            .contentMarginsDisabled()
    }
}

extension SpecFamily {
    /// The spec size drawn in a widget of `family` (ADR-037); nil for sizes we don't draw.
    init?(_ family: WidgetFamily) {
        switch family {
        case .systemSmall: self = .small
        case .systemMedium: self = .medium
        case .systemLarge: self = .large
        case .accessoryCircular: self = .circular
        case .accessoryRectangular: self = .rectangular
        case .accessoryInline: self = .inline
        default:
            if WidgetFamily.extraLargePortrait.contains(family) {
                self = .xlarge
            } else if family == .systemExtraLarge {
                self = .large
            } else {
                return nil
            }
        }
    }
}

extension WidgetFamily {
    init(_ size: SpecFamily) {
        switch size {
        case .small: self = .systemSmall
        case .medium: self = .systemMedium
        case .large: self = .systemLarge
        case .xlarge: self = WidgetFamily.extraLargePortrait.first ?? .systemLarge
        case .circular: self = .accessoryCircular
        case .rectangular: self = .accessoryRectangular
        case .inline: self = .accessoryInline
        }
    }

    /// iOS 27's 4 × 6 portrait widget (ADR-030), where the SDK and the system have it. Xcode 16 and 26
    /// don't offer it on iOS, so older toolchains compile without it.
    static var extraLargePortrait: [WidgetFamily] {
        // Only builds with the iOS 27 SDK (Xcode 27, condition WS_XL27, set by the IPA job) compile it in.
        #if WS_XL27
        if #available(iOS 27.0, *) { return [.systemExtraLargePortrait] }
        #endif
        return []
    }
}

struct MyWidgetEntry: TimelineEntry {
    enum Content {
        case design(SavedDesign, CGImage?)
        /// The extension can't see the app's container (no App Group, ADR-005).
        case noAppGroup
        /// Shared, but no saved design fits this size yet.
        case noDesign
        /// Designs were deleted and none fits this size now.
        case deleted
    }

    var specUnavailable: Bool {
        if case .design = content { return false }
        return true
    }

    let date: Date
    let content: Content
    /// The widget's size: a design with a layout for it draws that one (ADR-037).
    var size: SpecFamily = .small
    /// Real data for a design (ADR-016).
    var inputs = LiveInputs()
    var gap: DataGap?
}

struct MyWidgetProvider: TimelineProvider {
    let size: SpecFamily

    func placeholder(in context: Context) -> MyWidgetEntry {
        MyWidgetEntry(date: .now, content: .noDesign, size: size)
    }

    func getSnapshot(in context: Context, completion: @escaping (MyWidgetEntry) -> Void) {
        Task {
            var snapshot = Self.entry(size: size, date: .now)
            if case .design(let design, _) = snapshot.content {
                let spec = design.spec.layout(for: size)
                snapshot.inputs = await WidgetData.cachedInputs(for: spec)
                snapshot.gap = LiveData.gap(for: spec, snapshot.inputs)
            }
            completion(snapshot)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MyWidgetEntry>) -> Void) {
        Task {
            let now = Date.now
            let first = Self.entry(size: size, date: now)
            guard case .design(let design, _) = first.content else {
                WidgetLog.add("my \(size.rawValue): \(Self.describe(first.content))")
                // The app reloads all timelines when a design changes; also check hourly.
                completion(Timeline(entries: [first], policy: .after(now.addingTimeInterval(3600))))
                return
            }
            let spec = design.spec.layout(for: size)
            let kind = "WidgetStudio.my.\(size.rawValue)"
            let wanted = WidgetData.Wanted(spec: spec, design: design)
            let mode = design.refresh ?? .smart
            let (inputs, pace) = await WidgetData.timeline(wanted, kind: kind, mode: mode, now: now)
            let gap = LiveData.gap(for: spec, inputs)
            let (dates, reload) = LiveSchedule.make(for: spec, inputs: inputs, mode: mode, answering: pace == .answering, now: now)
            let entries = dates.map { MyWidgetEntry(date: $0, content: first.content, size: size, inputs: inputs, gap: gap) }
            WidgetLog.add("my \(size.rawValue): \(Self.describe(first.content)), \(entries.count) entries")
            // At least hourly: another design may be the newest one by then.
            let next = min(reload, now.addingTimeInterval(3600))
            completion(Timeline(entries: entries, policy: .after(next)))
            LiveSchedule.finished(kind: kind, item: "design:" + design.id, wanted: wanted, entries: dates.count, next: next, now: now)
        }
    }

    static func entry(size: SpecFamily, date: Date) -> MyWidgetEntry {
        let store = SharedStore()
        guard store.isShared else { return MyWidgetEntry(date: date, content: .noAppGroup, size: size) }
        guard let design = store.newest(fitting: size) else {
            return MyWidgetEntry(date: date, content: .noDesign, size: size)
        }
        let image = design.imageFile.flatMap(store.image(named:))
        return MyWidgetEntry(date: date, content: .design(design, image), size: size)
    }

    static func describe(_ content: MyWidgetEntry.Content) -> String {
        switch content {
        case .design(let design, _): "design \(design.templateID)"
        case .noAppGroup: "no App Group"
        case .noDesign: "no design"
        case .deleted: "design deleted"
        }
    }
}

struct MyWidgetView: View {
    let entry: MyWidgetEntry

    var body: some View {
        if entry.size.isLockScreen, entry.specUnavailable {
            AccessoryPrompt(size: entry.size)
        } else {
            content
        }
    }

    @ViewBuilder private var content: some View {
        switch entry.content {
        case .design(let design, let image):
            if let gap = entry.gap {
                DataGapView(gap: gap, title: design.name)
            } else {
                SpecWidgetContent(spec: design.spec, context: design.renderContext(
                    date: entry.date, language: RenderContext.preferredLanguage,
                    data: LiveData.snapshot(entry.inputs, now: entry.date), image: image,
                    defaultClock: entry.inputs.settings.clockFormat
                ).with(artwork: entry.inputs.device.artwork), size: entry.size)
                .environment(\.specActionButton, WidgetActionButtons.make("WidgetStudio.my.\(entry.size.rawValue)"))
                .freshness(entry.inputs, family: entry.size)
            }
        case .noAppGroup:
            MyWidgetMessage(text: "widget.mywidget.noAppGroup")
        case .noDesign:
            MyWidgetMessage(text: "widget.mywidget.empty")
        case .deleted:
            MyWidgetMessage(text: "widget.mywidget.deleted")
        }
    }
}

/// Plain text in system fonts, in the app's language; renders on every install.
struct MyWidgetMessage: View {
    let text: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "rectangle.stack")
                .font(.title3)
                .foregroundStyle(Color(hex: "#E2231A"))
            Text("widget.mywidget.name")
                .font(.caption.weight(.semibold))
            Text(text)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .containerBackground(Color(white: 0.055), for: .widget)
        .widgetURL(URL(string: "widgetstudio://mywidgets"))
    }
}

struct AccessoryPrompt: View {
    let size: SpecFamily

    var body: some View {
        Group {
            if size == .circular {
                Image(systemName: "square.and.pencil").font(.title2).accessibilityLabel(Text("widget.lock.edit"))
            } else {
                Label("widget.lock.edit", systemImage: "square.and.pencil").font(.caption).lineLimit(1)
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }
}
