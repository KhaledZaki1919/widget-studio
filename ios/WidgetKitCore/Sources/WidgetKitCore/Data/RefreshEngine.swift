import Foundation
#if os(iOS)
import WidgetKit
#endif

public enum RefreshEngine {
    /// The source groups a spec reads, with prices and custom data by their catalog name.
    static func sources(of spec: WidgetSpec) -> Set<String> {
        var sources = Set(DataRequirements.groups(for: spec).map(\.rawValue))
        if DataRequirements.bindingNames(in: spec).contains(where: { $0.hasPrefix("stock.") || $0.hasPrefix("feed.") }) { sources.insert("market") }
        return sources
    }

    /// When a widget asks for its next timeline: as soon as one of its sources can have something new, by the catalog's table.
    /// `quarter` for what the phone knows, an hour for weather and what follows from the place. iOS takes it as a wish.
    public static func deadline(for spec: WidgetSpec, now: Date, planned: Date?, mode: RefreshMode = .smart) -> Date {
        let next = planned ?? now.addingTimeInterval(6 * 3600)
        guard let delay = mode.delay else { return next }
        let waits = sources(of: spec).compactMap { source -> TimeInterval? in
            guard let policy = SourcePolicy.of(source), policy.ios.contains(.schedule) || policy.needs.contains("location") else { return nil }
            if source == "weather" || source == "location" || source == "prayer" { return 3600 }
            return source == "refresh" ? nil : 900
        }
        return waits.min().map { min(next, now.addingTimeInterval($0 * delay)) } ?? next
    }

    #if os(iOS)
    /// Reloads the placed widgets that read one of `groups`. What a configurable widget shows is in `WidgetIndex`; a kind it
    /// doesn't know yet is reloaded, because its design can read anything.
    public static func changed(_ groups: Set<Bindings.Group>, reason: String) async {
        let requested = Date.now
        let kinds: Set<String>? = await withCheckedContinuation { continuation in
            WidgetCenter.shared.getCurrentConfigurations { result in
                continuation.resume(returning: (try? result.get()).map { Set($0.map(\.kind)) })
            }
        }
        guard let kinds else {
            ReloadLog.record(kind: "all", reason: reason, now: requested)
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        let index = WidgetIndex.load()
        let wanted = kinds.filter { $0.hasPrefix("WidgetStudio.") && reads($0, groups, index: index) }.sorted()
        for kind in wanted { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
        ReloadLog.record(kinds: wanted, reason: reason, now: requested)
    }

    /// After a tap in the widget `kind` (ADR-068). iOS always rebuilds the tapped widget once the action returns, so only the
    /// other widgets that show the same thing are asked for here; nothing is waited for and no design is read.
    public static func tapped(_ kind: String?, scope: String?, groups: Set<Bindings.Group>) {
        for other in WidgetIndex.others(than: kind, scope: scope, groups: groups) { WidgetCenter.shared.reloadTimelines(ofKind: other) }
    }
    #endif

    static func reads(_ kind: String, _ groups: Set<Bindings.Group>, index: [String: [WidgetIndex.Shown]], now: Date = .now) -> Bool {
        if let known = WidgetIndex.reads(kind, groups, in: index, now: now) { return known }
        // Built before the index, or never drawn: a template's own kind names its template.
        if kind.hasPrefix("WidgetStudio.my.") || kind.hasPrefix("WidgetStudio.pick.") { return true }
        guard let spec = TemplateLibrary.template(id: String(kind.dropFirst("WidgetStudio.".count))) else { return false }
        return spec.layoutFamilies.contains { !DataRequirements.groups(for: spec.layout(for: $0)).isDisjoint(with: groups) }
    }
}
