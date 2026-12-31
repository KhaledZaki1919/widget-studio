import SwiftUI
import WidgetKit
import WidgetKitCore

/// Store mode (default, ADR-014): one widget per template (ADR-013) in category bundles, one
/// "My widget" per size, and the check widget. Developer mode (WS_DEVELOPER): the configurable
/// widget for saved designs and templates, and the check widget. Each block stays within the
/// builder's limit of 10 widgets.
/// "My widget" per size, the Lock Screen templates and the Live Activity (ADR-031), as one block.
struct SurfaceWidgets: WidgetBundle {
    var body: some Widget {
        MyWidgets().body
        LockTemplateWidgets().body
        DataTemplateWidgets().body
        StudioLiveActivityWidget()
    }
}

@main
struct WidgetStudioWidgetsBundle: WidgetBundle {
    var body: some Widget {
        #if WS_DEVELOPER
        DeveloperWidgets().body
        LockTemplateWidgets().body
        DataTemplateWidgets().body
        StudioLiveActivityWidget()
        #else
        TimeTemplateWidgets().body
        WeatherTemplateWidgets().body
        HealthTemplateWidgets().body
        PrayerTemplateWidgets().body
        CountdownTemplateWidgets().body
        PhotoTemplateWidgets().body
        TilesTemplateWidgets().body
        CounterTemplateWidgets().body
        SurfaceWidgets().body
        #endif
        if #available(iOS 18.0, *) {
            QuickActionControl()
        }
        #if DEBUG || (WS_DEVELOPER && !WS_APPSTORE)
        // Install checks (Diagnostics, ADR-005); large shows the widget step log. Not in release
        // builds (M6) nor in the App Store build (WS_APPSTORE, ADR-040): the gallery shows only real widgets.
        ProbeWidget()
        #endif
    }
}
