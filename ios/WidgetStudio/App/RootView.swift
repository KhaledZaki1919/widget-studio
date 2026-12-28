import MediaPlayer
import SwiftUI
import UIKit
import WidgetKit
import WidgetKitCore

/// Five tabs: gallery, My widgets, Create, Tasks and Settings. Diagnostics
/// opens from the Library toolbar button (until M6), a long press on the version, or the check
/// widget (`widgetstudio://diagnostics`).
struct RootView: View {
    @Environment(AppState.self) private var appState
    @State private var showDiagnostics = false
    @State private var showQibla = false
    /// What a widget tap couldn't do here, and why (ADR-027).
    @State private var actionHint: String?
    /// ADR-044: the app's own camera (only when the Camera app can't be opened) and the torch.
    @State private var showCamera = false
    @State private var showTorch = false
    @Environment(TilesModel.self) private var tiles
    @Environment(ProStore.self) private var pro
    @Environment(\.scenePhase) private var scenePhase
    /// ADR-053: a critical update and the optional launch offer, each at most once per launch.
    @State private var criticalUpdate: CriticalUpdate?
    @State private var sawCriticalUpdate = false
    @State private var offer: UpgradeRequest?

    private struct CriticalUpdate: Identifiable {
        let id: String
    }

    private func showNotices() {
        guard !appState.isShowingOnboarding, scenePhase == .active else { return }
        if case .critical(let version)? = RemoteModel.shared.controls.updateNotice {
            guard !sawCriticalUpdate else { return }
            sawCriticalUpdate = true
            criticalUpdate = CriticalUpdate(id: version)
        } else if offer == nil, !appState.isCreatingFromImage, !appState.isImportingQR, RemoteModel.shared.shouldOfferPro(to: pro.membership) {
            offer = UpgradeRequest(.general)
        }
    }

    private func handle(_ outcome: WidgetActions.Outcome) {
        switch outcome {
        case .compass: showQibla = true
        case .camera: showCamera = true
        case .torch: showTorch = true
        case .addTask:
            appState.tab = .tasks
            appState.isAddingTask = true
        case .hint(let text): actionHint = text
        case .done: break
        }
    }

    private func requestMusicAccess(_ command: String) {
        guard RemoteModel.shared.controls.isOn(.music) else {
            actionHint = RemoteModel.shared.controls.pausedText(.music)
            return
        }
        Task { @MainActor in
            if MPMediaLibrary.authorizationStatus() == .notDetermined {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    MPMediaLibrary.requestAuthorization { _ in continuation.resume() }
                }
            }
            guard MediaControl.isAuthorized else {
                actionHint = RenderContext.preferredLanguage.hasPrefix("ar")
                    ? "اسمح بالوصول إلى الموسيقى في الإعدادات للتحكم في Apple Music."
                    : "Allow Media & Apple Music in Settings to control Apple Music."
                return
            }
            _ = await MediaControl.send(command)
            await RefreshEngine.changed([.media], reason: command)
        }
    }

    var body: some View {
        @Bindable var appState = appState
        @Bindable var tiles = tiles
        TabView(selection: $appState.tab) {
            NavigationStack {
                // Diagnostics is hidden (M6): long-press the version at the bottom of the Library
                // or in Settings, or open widgetstudio://diagnostics.
                LibraryView(onLongPressVersion: { showDiagnostics = true })
                    .navigationTitle("library.title")
                    .navigationDestination(isPresented: $showDiagnostics) {
                        DiagnosticsView()
                    }
            }
            .tabItem { Label("tab.library", systemImage: "square.grid.2x2.fill") }
            .tag(AppState.Tab.library)

            NavigationStack {
                MyWidgetsView()
            }
            .tabItem { Label("tab.myWidgets", systemImage: "rectangle.stack.fill") }
            .tag(AppState.Tab.myWidgets)

            NavigationStack {
                CreateView()
            }
            .tabItem { Label("tab.create", systemImage: "plus.app.fill") }
            .tag(AppState.Tab.create)

            NavigationStack {
                TasksView()
            }
            .tabItem { Label("tab.tasks", systemImage: "checklist") }
            .tag(AppState.Tab.tasks)

            NavigationStack {
                SettingsView()
            }
            .tabItem { Label("tab.settings", systemImage: "gearshape.fill") }
            .tag(AppState.Tab.settings)
        }
        .fullScreenCover(isPresented: $appState.isShowingOnboarding) {
            OnboardingView(permissionsOnly: appState.onboardingPermissionsOnly, onFinish: appState.finishOnboarding)
        }
        .sheet(isPresented: $appState.isCreatingFromImage) {
            // With both ways of making one switched off there is nothing to open; otherwise the screen says which is.
            FeatureGate(feature: RemoteModel.shared.controls.isOn(.externalAI) ? .externalAI : .aiCreation) {
                CreateFromImageView().interactiveDismissDisabled()
            }
        }
        .sheet(isPresented: $showQibla) {
            NavigationStack {
                QiblaView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("common.done") { showQibla = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $appState.isImportingQR) { FeatureGate(feature: .widgetImport) { QRImportView() } }
        .sheet(item: $criticalUpdate) { CriticalUpdateView(version: $0.id) }
        .paywall($offer)
        .onChange(of: scenePhase, initial: true) { _, _ in showNotices() }
        .onChange(of: RemoteModel.shared.controls.configuration.revision) { _, _ in showNotices() }
        .onChange(of: pro.membership.isKnown) { _, _ in showNotices() }
        .fullScreenCover(isPresented: $showCamera) { CameraView().ignoresSafeArea() }
        .sheet(isPresented: $showTorch) { TorchView().presentationDetents([.medium]) }
        .sheet(item: $tiles.request) { request in
            NavigationStack {
                TileSetupView(name: request.name, failed: request.failed)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("common.cancel") { tiles.request = nil }
                        }
                    }
            }
        }
        .alert("action.hint.title", isPresented: Binding(get: { actionHint != nil }, set: { if !$0 { actionHint = nil } })) {
            Button("common.done") { actionHint = nil }
        } message: {
            Text(verbatim: actionHint ?? "")
        }
        .onAppear(perform: AppInfo.touchHeartbeat)
        .onOpenURL { url in
            // A .json or .zip opened or shared to the app starts bulk import (ADR-027).
            if url.isFileURL {
                appState.isCreatingFromImage = false
                appState.isImportingQR = false
                appState.tab = .myWidgets
                appState.pendingBulk = BulkRequest(urls: [url])
                return
            }
            guard url.scheme == "widgetstudio" else { return }
            switch url.host() {
            case "diagnostics":
                appState.tab = .library
                showDiagnostics = true
            case "mywidgets":
                appState.tab = .myWidgets
            case "settings", "activity":
                appState.tab = .settings
            case "qibla":
                showQibla = true
            case "action":
                let command = url.lastPathComponent
                if MediaControl.isTransport(command) {
                    requestMusicAccess(command)
                    return
                }
                handle(WidgetActions.perform(url, tiles: tiles, later: handle))
            case "tiles":
                handle(WidgetActions.tileSetup(url, tiles: tiles, later: handle))
            default:
                break
            }
        }
    }
}

/// Actions a widget button sends to the app (`widgetstudio://action/<action>?arg=…`, ADR-016,
/// ADR-027). The catalog decides: a Shortcut action goes to `TilesModel`, an action the OS forbids
/// shows its hint, the rest open what they name. Actions the extension runs itself never come here.
enum WidgetActions {
    enum Outcome: Equatable {
        case done
        case compass
        case camera
        case torch
        case addTask
        case hint(String)
    }

    /// `later` gets what turns out only after iOS tried to open a link.
    @MainActor
    static func perform(_ url: URL, tiles: TilesModel, later: @escaping @MainActor (Outcome) -> Void) -> Outcome {
        let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let arg = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "arg" }?.value ?? ""
        let language = RenderContext.preferredLanguage
        guard let capability = Capabilities.action(id) else { return .done }
        if capability.support(on: .ios) == .unsupported {
            return .hint(capability.hintText(language: language, platform: .ios))
        }
        if let name = ShortcutLinks.fallback(action: id, argument: arg) {
            guard RemoteModel.shared.controls.isOn(.shortcuts) else { return .hint(RemoteModel.shared.controls.pausedText(.shortcuts)) }
            if tiles.status(name) != .ready, let direct = DirectActions.action(shortcutName: name).flatMap({ Capabilities.action($0) }) {
                return openInApp(direct, argument: "", language: language, later: later)
            }
            tiles.tap(name)
            return .done
        }
        // A Shortcut the user linked for the torch or the brightness also works with the app closed.
        if id == "system.toggle.torch" || id.hasPrefix("brightness."), let name = capability.shortcut?.name, tiles.status(name) == .ready {
            tiles.run(name)
            return .done
        }
        if id == ButtonLayer.Action.shortcutRun.rawValue { return .hint(needsValue(capability, language: language)) }
        return openInApp(capability, argument: arg, language: language, later: later)
    }

    @MainActor
    private static func openInApp(_ capability: Capability, argument arg: String, language: String,
                                  later: @escaping @MainActor (Outcome) -> Void) -> Outcome {
        let id = capability.id
        switch id {
        case "open.app":
            return .done
        case "compass.open":
            return .compass
        case "task.add":
            return .addTask
        case "open.url":
            guard let target = URL(string: arg), let scheme = target.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
                return .hint(needsValue(capability, language: language))
            }
            UIApplication.shared.open(target)
        case "open.deeplink":
            guard AppLink.isAllowed(arg), let target = URL(string: arg) else {
                return .hint(needsValue(capability, language: language))
            }
            open([target]) { later(cannotOpen(AppLink.named(arg)?.title(language: language) ?? arg, language: language)) }
        case "system.toggle.torch":
            return .torch
        case "brightness.up", "brightness.down":
            let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
            guard let screen else { return .done }
            screen.brightness = min(max(screen.brightness + (id == "brightness.up" ? 0.1 : -0.1), 0), 1)
        case "call.dial", "message.open":
            let digits = arg.filter { $0.isNumber || $0 == "+" }
            guard !digits.isEmpty, let target = URL(string: (id == "call.dial" ? "tel:" : "sms:") + digits) else {
                return .hint(needsValue(capability, language: language))
            }
            UIApplication.shared.open(target)
        default:
            let links = DirectActions.links(for: id).compactMap(URL.init(string:))
            guard !links.isEmpty else { return .hint(capability.hintText(language: language, platform: .ios)) }
            open(links) {
                if id == "camera.open", CameraView.isAvailable {
                    later(.camera)
                } else {
                    later(cannotOpen(id == "assistant.open" ? "ChatGPT / Gemini / Claude" : capability.title.resolved(language: language),
                                     language: language))
                }
            }
        }
        return .done
    }

    /// Opens the first link iOS accepts; `failed` runs when it accepts none.
    @MainActor
    private static func open(_ links: [URL], failed: @escaping @MainActor () -> Void) {
        guard let link = links.first else { return failed() }
        UIApplication.shared.open(link, options: [:]) { opened in
            guard !opened else { return }
            Task { @MainActor in open(Array(links.dropFirst()), failed: failed) }
        }
    }

    private static func cannotOpen(_ name: String, language: String) -> Outcome {
        .hint(language.hasPrefix("ar") ? "تعذّر فتح «\(name)». تأكد أن التطبيق مثبت على جهازك." : "Couldn't open \(name). Check that the app is installed.")
    }

    private static func needsValue(_ capability: Capability, language: String) -> String {
        let name = capability.title.resolved(language: language)
        return language == "ar" ? "اضبط قيمة «\(name)» في المحرر أولًا." : "Set the value for \(name) in the editor first."
    }

    /// `widgetstudio://tiles/setup?name=…[&error=1]`: a tile's setup screen, or Shortcuts' error callback.
    @MainActor
    static func tileSetup(_ url: URL, tiles: TilesModel, later: @escaping @MainActor (Outcome) -> Void) -> Outcome {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let name = items.first(where: { $0.name == "name" })?.value, !name.isEmpty else { return .done }
        let failed = items.contains { $0.name == "error" }
        if failed { tiles.shortcutFailed(name) }
        if let direct = DirectActions.action(shortcutName: name).flatMap({ Capabilities.action($0) }) {
            return openInApp(direct, argument: "", language: RenderContext.preferredLanguage, later: later)
        }
        if !failed {
            tiles.request = TileSetupRequest(name: name, failed: tiles.status(name) == .failed)
        }
        return .done
    }
}

extension LocalizedStringKey {
    /// A key put together in code. `LocalizedStringKey("area.\(name)")` looks up "area.%@" and shows the raw key instead.
    init(key: String) { self.init(key) }
}

enum AppInfo {
    /// Static pages on GitHub Pages (site/, M6), in the app's language.
    static var privacyURL: URL { page("privacy") }
    static var termsURL: URL { page("terms") }
    static var supportURL: URL { page("support") }

    private static func page(_ name: String) -> URL {
        let anchor = RenderContext.preferredLanguage == "ar" ? "ar" : "en"
        return URL(string: "https://khaledzaki1919.github.io/widget-studio/\(name).html#\(anchor)")
            ?? URL(fileURLWithPath: "/")
    }

    static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    /// Refreshes the app heartbeat (keeping the test value) and asks the widget to reload.
    static func touchHeartbeat() {
        writeHeartbeat(changeValue: 0)
    }

    @discardableResult
    static func writeHeartbeat(changeValue delta: Int) -> Error? {
        let location = AppGroupResolver.resolve()
        let store = ProbeStore(location: location)
        let value = (store.readAppHeartbeat()?.testValue ?? 0) + delta
        do {
            try store.writeAppHeartbeat(AppHeartbeat(
                date: .now,
                bundleID: Bundle.main.bundleIdentifier ?? "",
                appGroupID: location.appGroupID,
                testValue: value
            ))
        } catch {
            return error
        }
        AppReloads.all("action from a widget link")
        return nil
    }
}
