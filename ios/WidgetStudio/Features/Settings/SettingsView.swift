import SwiftUI
import UIKit
import WidgetKitCore

/// Settings (brief §7.6, M4): weather units, prayer calculation method, step goal, location and
/// Health permissions, the Shortcut tiles guide. In store mode the widget can't see these
/// settings (no App Group) and uses the defaults, which the note says (ADR-016).
struct SettingsView: View {
    @Environment(LiveDataModel.self) private var live
    @Environment(DesignsModel.self) private var designs
    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL
    @Environment(ProStore.self) private var pro
    @State private var upgrade: UpgradeRequest?
    @State private var showDiagnostics = false
    private let language = RenderContext.preferredLanguage

    var body: some View {
        List {
            if !designs.isShared {
                Section {
                    Label("settings.storeMode", systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("ax.settings.storeMode")
                }
            }
            Section {
                NavigationLink { MembershipView() } label: {
                    SettingsIcon(symbol: "crown.fill", color: ProTheme.red) {
                        LabeledContent("pro.member.title") {
                            if let plan = pro.membership.plan { Text(plan.title) } else if pro.membership.isKnown { Text("pro.member.free") }
                        }
                    }
                }
                .accessibilityIdentifier("ax.settings.membership")
                if pro.membership.isKnown, !pro.membership.isPro {
                    Button { upgrade = UpgradeRequest(.general) } label: {
                        HStack { Text("pro.upgrade"); Spacer(); ProBadge() }
                    }
                    .accessibilityIdentifier("ax.settings.upgrade")
                }
            }
            Section {
                NavigationLink {
                    AISettingsView()
                } label: {
                    SettingsIcon(symbol: "sparkles", color: .purple) { Text("ai.title") }
                }
                .accessibilityIdentifier("ax.settings.ai")
                Picker(selection: binding(\.clockFormat)) {
                    Text("settings.clock.device").tag(ClockFormat.device)
                    Text("settings.clock.h12").tag(ClockFormat.h12)
                    Text("settings.clock.h24").tag(ClockFormat.h24)
                } label: {
                    SettingsIcon(symbol: "clock.fill", color: .gray) { Text("settings.clock") }
                }
                .accessibilityIdentifier("ax.settings.clock")
                Picker(selection: binding(\.temperatureUnit)) {
                    Text("settings.units.celsius").tag(AppSettings.TemperatureUnit.celsius)
                    Text("settings.units.fahrenheit").tag(AppSettings.TemperatureUnit.fahrenheit)
                } label: {
                    SettingsIcon(symbol: "thermometer.medium", color: .cyan) { Text("settings.units") }
                }
                .accessibilityIdentifier("ax.settings.units")
            } header: {
                Text("settings.general")
            } footer: {
                Text("settings.clock.footer")
            }
            Section {
                Picker(selection: binding(\.prayerMethod)) {
                    ForEach(PrayerCalculator.methods, id: \.self) { method in
                        Text(verbatim: Self.methodName(method, language: language)).tag(method)
                    }
                } label: {
                    SettingsIcon(symbol: "moon.stars.fill", color: .indigo) { Text("settings.prayer.method") }
                }
                .accessibilityIdentifier("ax.settings.method")
                NavigationLink { QiblaView() } label: {
                    SettingsIcon(symbol: "location.north.circle.fill", color: .green) { Text("compass.title") }
                }
                .accessibilityIdentifier("ax.settings.qibla")
                Toggle(isOn: binding(\.tasbeehAutoAdvance)) {
                    SettingsIcon(symbol: "arrow.triangle.2.circlepath", color: .teal) { Text("tasbeeh.autoAdvance") }
                }
                .accessibilityIdentifier("ax.settings.autoAdvance")
                NavigationLink {
                    DhikrListView()
                } label: {
                    SettingsIcon(symbol: "list.bullet", color: .teal) {
                        LabeledContent("tasbeeh.list", value: "\(live.settings.dhikrList.count)")
                    }
                }
                .accessibilityIdentifier("ax.settings.dhikrs")
            } header: {
                Text("settings.prayer")
            } footer: {
                Text("settings.prayer.footer")
            }
            Section("settings.health") {
                Stepper(value: binding(\.stepGoal), in: 1000...40000, step: 500) {
                    SettingsIcon(symbol: "figure.walk", color: .pink) {
                        LabeledContent("settings.steps.goal", value: "\(live.settings.stepGoal)")
                    }
                }
                .accessibilityIdentifier("ax.settings.stepGoal")
            }
            Section("settings.widgets") {
                NavigationLink { TilesListView() } label: {
                    SettingsIcon(symbol: "square.grid.2x2.fill", color: .orange) { Text("tiles.list.title") }
                }
                .accessibilityIdentifier("ax.settings.tiles")
                NavigationLink { QuickActionView() } label: {
                    SettingsIcon(symbol: "switch.2", color: .gray) { Text("settings.control.title") }
                }
                .accessibilityIdentifier("ax.settings.control")
                NavigationLink { BatteryAccuracyView() } label: {
                    SettingsIcon(symbol: "battery.75percent", color: .green) { Text("settings.battery.title") }
                }
                .accessibilityIdentifier("ax.settings.battery")
                NavigationLink { LiveActivityView() } label: {
                    SettingsIcon(symbol: "timer", color: .red) { Text("live.title.screen") }
                }
                .accessibilityIdentifier("ax.settings.live")
                NavigationLink { BackupView() } label: {
                    SettingsIcon(symbol: "externaldrive.fill", color: .blue) { Text("share.backup.title") }
                }
                .accessibilityIdentifier("ax.settings.backup")
                NavigationLink { ShortcutGuideView() } label: {
                    SettingsIcon(symbol: "square.stack.3d.up.fill", color: .mint) { Text("settings.shortcuts.guide") }
                }
                .accessibilityIdentifier("ax.settings.shortcutGuide")
            }
            permissionsSection
            Section("settings.about") {
                Button { appState.showIntroduction() } label: {
                    SettingsIcon(symbol: "sparkles.rectangle.stack.fill", color: .accentColor) { Text("settings.intro").foregroundStyle(.primary) }
                }
                .accessibilityIdentifier("ax.settings.intro")
                Link(destination: AppInfo.privacyURL) {
                    SettingsIcon(symbol: "hand.raised.fill", color: .blue) { Text("settings.privacy").foregroundStyle(.primary) }
                }
                .accessibilityIdentifier("ax.settings.privacy")
                if AdsModel.shared.showsPrivacyChoices { AdPrivacyRow() }
                Link(destination: AppInfo.termsURL) {
                    SettingsIcon(symbol: "doc.text.fill", color: .gray) { Text("pro.terms").foregroundStyle(.primary) }
                }
                .accessibilityIdentifier("ax.settings.terms")
                Link(destination: AppInfo.supportURL) {
                    SettingsIcon(symbol: "questionmark.circle.fill", color: .gray) { Text("settings.support").foregroundStyle(.primary) }
                }
                .accessibilityIdentifier("ax.settings.support")
                WeatherCredit()
                // Visible, so nothing in the app is hidden from App Review (ADR-044); the long press stays.
                NavigationLink { DiagnosticsView() } label: {
                    SettingsIcon(symbol: "stethoscope", color: .gray) { Text("diag.title") }
                }
                .accessibilityIdentifier("ax.settings.diagnostics")
                LabeledContent("settings.version", value: AppInfo.versionText)
                    .contentShape(Rectangle())
                    .onLongPressGesture { showDiagnostics = true }
                    .accessibilityIdentifier("ax.settings.version")
            }
        }
        .paywall($upgrade)
        .navigationTitle("settings.title")
        .navigationDestination(isPresented: $showDiagnostics) { DiagnosticsView() }
        .task { await live.refresh() }
        .refreshable { await live.refresh() }
    }

    private var permissionsSection: some View {
        Section {
            LabeledContent("settings.location") {
                Text(locationStatus).foregroundStyle(live.isLocationAllowed ? .green : .secondary)
            }
            if live.authorization == .notDetermined {
                Button("settings.location.allow", action: live.requestLocation)
                    .accessibilityIdentifier("ax.settings.location.allow")
            } else if !live.isLocationAllowed {
                Button("settings.openSystemSettings", action: openSystemSettings)
            }
            LabeledContent("settings.healthAccess") {
                Text(healthStatus).foregroundStyle(healthOK ? .green : .secondary)
            }
            Button("settings.health.allow") { Task { await live.requestHealth() } }
                .accessibilityIdentifier("ax.settings.health.allow")
        } header: {
            Text("settings.permissions")
        } footer: {
            Text("settings.permissions.footer")
        }
    }

    private var locationStatus: LocalizedStringKey {
        switch live.authorization {
        case .authorizedWhenInUse, .authorizedAlways: "settings.status.allowed"
        case .denied, .restricted: "settings.status.denied"
        default: "settings.status.notAsked"
        }
    }

    private var healthOK: Bool {
        if case .success? = live.inputs.health { return true }
        return false
    }

    private var healthStatus: LocalizedStringKey {
        switch live.inputs.health {
        case .success?: "settings.status.reading"
        case .failure(.unavailable)?: "settings.status.unavailable"
        case .failure(.noData)?: "settings.status.noData"
        case .failure(.error)?: "settings.status.error"
        case nil: "settings.status.notAsked"
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(get: { live.settings[keyPath: keyPath] }, set: { value in live.update { $0[keyPath: keyPath] = value } })
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    /// Display names of adhan-swift's methods.
    static func methodName(_ method: String, language: String) -> String {
        let names: [String: (en: String, ar: String)] = [
            "egyptian": ("Egyptian General Authority of Survey", "الهيئة المصرية العامة للمساحة"),
            "muslimWorldLeague": ("Muslim World League", "رابطة العالم الإسلامي"),
            "ummAlQura": ("Umm al-Qura, Makkah", "أم القرى، مكة"),
            "dubai": ("Dubai", "دبي"),
            "kuwait": ("Kuwait", "الكويت"),
            "qatar": ("Qatar", "قطر"),
            "karachi": ("University of Islamic Sciences, Karachi", "جامعة العلوم الإسلامية، كراتشي"),
            "northAmerica": ("ISNA, North America", "الجمعية الإسلامية لأمريكا الشمالية"),
            "moonsightingCommittee": ("Moonsighting Committee", "لجنة رؤية الهلال"),
            "singapore": ("Singapore", "سنغافورة"),
            "turkey": ("Diyanet, Turkey", "رئاسة الشؤون الدينية، تركيا"),
            "tehran": ("Institute of Geophysics, Tehran", "معهد الجيوفيزياء، طهران"),
        ]
        guard let name = names[method] else { return method }
        return language == "ar" ? name.ar : name.en
    }
}

/// How to make a Shortcut for a tile (brief §2: tiles run Shortcuts, iOS widgets can't toggle settings).
struct ShortcutGuideView: View {
    var body: some View {
        List {
            Section {
                Text("guide.intro").font(.callout)
            }
            Section("guide.steps") {
                ForEach(1...5, id: \.self) { step in
                    Label {
                        Text(LocalizedStringKey(key: "guide.step\(step)"))
                    } icon: {
                        Text(verbatim: "\(step)")
                            .font(.caption.weight(.bold))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.accentColor.opacity(0.2)))
                    }
                }
            }
            Section("guide.examples") {
                Text("guide.examples.body").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("settings.shortcuts.guide")
    }
}
