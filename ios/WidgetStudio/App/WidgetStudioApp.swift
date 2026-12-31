import SwiftUI
import MediaPlayer
import Combine
import WidgetKitCore

@main
struct WidgetStudioApp: App {
    @State private var designs = DesignsModel()
    @State private var appState = AppState()
    /// Purchases and membership; its transaction listener starts with the app (ADR-048).
    @State private var pro = ProStore(isLive: !Self.isUnitTestHost)
    /// Unit tests make their own store; the host app must not answer their transactions first.
    private static var isUnitTestHost: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        #else
        false
        #endif
    }
    /// Real data for previews and Settings (M4, ADR-016).
    @State private var live = LiveDataModel()
    /// Shortcut tiles' setup and runs (ADR-017).
    @State private var tiles = TilesModel()
    /// The Tasks tab: Apple Reminders (ADR-028).
    @State private var tasks = TasksModel()
    /// Online/offline for the AI flow's notice (M6).
    @State private var network = NetworkStatus()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        SharePackage.removeLeftovers()
        // UI tests launch with -uiTesting and start without saved designs.
        if ProcessInfo.processInfo.arguments.contains("-uiTesting") {
            let model = DesignsModel()
            model.deleteAll()
            #if DEBUG
            AdsModel.shared.resetForTesting()
            model.membership = { ProStore.testMembership ?? .free }
            #endif
            // AI starts from defaults, so the consent sheet shows every run.
            AISettings().save()
            // The introduction only when a test asks for it.
            let introDone = !ProcessInfo.processInfo.arguments.contains("-uiTestingOnboarding")
            UserDefaults.standard.set(introDone, forKey: AppState.onboardingDoneKey)
            UserDefaults.standard.set(introDone, forKey: AppState.permissionsSeenKey)
            let state = AppState()
            #if DEBUG
            // Tests of a Settings screen don't draw the gallery's live previews first (ADR-056).
            if ProcessInfo.processInfo.arguments.contains("-uiTestingSettingsTab") { state.tab = .settings }
            #endif
            _appState = State(initialValue: state)
            // App Store screenshots: a few saved designs in My widgets.
            if ProcessInfo.processInfo.arguments.contains("-uiTestingSeedDesigns") {
                Self.seedDesigns(into: model)
            }
            _designs = State(initialValue: model)
        }
        // UI tests of Create from image: canned replies, no key, no network.
        if ProcessInfo.processInfo.arguments.contains("-uiTestingStubAI") {
            AIService.overrideProvider = UITestingAIProvider(calendar: ProcessInfo.processInfo.arguments.contains("-uiTestingStubCalendar"))
        }
    }

    /// Four designs for the My widgets screenshot, named in the test's language.
    private static func seedDesigns(into model: DesignsModel) {
        let language = RenderContext.preferredLanguage
        let picks: [(String, String, String)] = [
            ("mono.prayer.day", "مواقيت اليوم", "Today's prayers"),
            ("mono.weather.forecast", "طقس القاهرة", "Cairo weather"),
            ("mono.clock.digital", "ساعة المكتب", "Desk clock"),
            ("mono.countdown.red", "العيد", "Holiday"),
        ]
        for (id, ar, en) in picks.reversed() {
            guard case .success(let spec) = TemplateLibrary.load(id: id) else { continue }
            try? model.save(SavedDesign(name: language == "ar" ? ar : en, template: spec), newPhoto: nil)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(pro)
                .environment(designs)
                .onAppear {
                    designs.membership = { pro.membership }
                    RemoteModel.shared.start()
                }
                .onChange(of: pro.membership, initial: true) { _, membership in AdsModel.shared.update(membership) }
                .environment(appState)
                .environment(live)
                .environment(tasks)
                .environment(tiles)
                .environment(network)
                .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)
                    .merge(with: NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification))) { _ in
                    live.deviceEvent(.device)
                }
                .onReceive(NotificationCenter.default.publisher(for: .MPMusicPlayerControllerNowPlayingItemDidChange)
                    .merge(with: NotificationCenter.default.publisher(for: .MPMusicPlayerControllerPlaybackStateDidChange))) { _ in
                    live.deviceEvent(.media)
                }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    AdsModel.shared.scenePhaseChanged(phase)
                    live.observeMusic(phase == .active)
                    live.watchDevice(phase == .active)
                    if phase == .active {
                        Task { await live.refresh() }
                        Task { await pro.refresh() }
                        RemoteModel.shared.refresh()
                    }
                    // ADR-030: whatever changed in the app shows on the home screen the user returns to.
                    if phase == .background { AppReloads.all("app went to the background") }
                }
        }
    }
}
