import Foundation
#if os(iOS)
import WidgetKit
#endif

public enum RefreshEngine {
    public static func deadline(for spec: WidgetSpec, now: Date, planned: Date?) -> Date {
        let groups = DataRequirements.groups(for: spec)
        let external = DataRequirements.bindingNames(in: spec).contains {
            $0.hasPrefix("stock.") || $0.hasPrefix("feed.")
        }
        var next = planned ?? now.addingTimeInterval(6 * 3600)
        if external || !groups.isDisjoint(with: [.device, .health, .tasks, .media, .audio, .system, .calendar, .reminders]) {
            next = min(next, now.addingTimeInterval(900))
        } else if !groups.isDisjoint(with: [.weather, .location, .prayer]) {
            next = min(next, now.addingTimeInterval(groups.contains(.weather) ? 1800 : 3600))
        }
        return next
    }

    #if os(iOS)
    /// A configurable kind can contain arbitrary user layouts. WidgetKit reloads
    /// by kind, so keep those kinds even when their configuration is opaque.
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
        for kind in kinds where kind.hasPrefix("WidgetStudio.") {
            if !kind.hasPrefix("WidgetStudio.my."), !kind.hasPrefix("WidgetStudio.pick.") {
                let id = String(kind.dropFirst("WidgetStudio.".count))
                guard let spec = TemplateLibrary.template(id: id),
                      spec.layoutFamilies.contains(where: {
                          !DataRequirements.groups(for: spec.layout(for: $0)).isDisjoint(with: groups)
                      }) else { continue }
            }
            ReloadLog.record(kind: kind, reason: reason, now: requested)
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
    }
    #endif
}
