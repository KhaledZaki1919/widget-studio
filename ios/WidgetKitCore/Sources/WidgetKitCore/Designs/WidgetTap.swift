import Foundation

/// What a tap on the whole widget does (ADR-043). It is a button layer over the whole canvas, below any
/// smaller buttons. iOS ignores links inside small, circular and inline widgets, so `SpecWidgetContent`
/// also hands this tap to the system as the widget's URL. Without one, a tap opens Widget Studio.
public enum WidgetTap {
    /// The field that holds the tap's link, Shortcut name or number.
    static let fieldPrefix = "tap_"

    /// The button that covers (nearly) the whole widget; any button of an inline widget.
    public static func button(in spec: WidgetSpec) -> (index: Int, button: ButtonLayer)? {
        let area = Double(spec.canvas.width * spec.canvas.height)
        for (index, layer) in spec.layers.enumerated().reversed() {
            guard case .button(let button) = layer.content, layer.when == nil else { continue }
            if spec.family == .inline || layer.frame.w * layer.frame.h > area * 0.6 { return (index, button) }
        }
        return nil
    }

    /// The action a tap runs now; nil when it only opens Widget Studio.
    public static func action(in spec: WidgetSpec) -> String? {
        button(in: spec).map(\.button.action.rawValue).flatMap { $0 == "open.app" ? nil : $0 }
    }

    /// The field with the tap's value, when its action takes one.
    public static func field(in spec: WidgetSpec) -> FieldSpec? {
        guard let arg = button(in: spec)?.button.arg, let raw = Bindings.soleBinding(arg),
              case .field(let key)? = Bindings.Name(raw) else { return nil }
        return spec.field(key)
    }

    /// Fields made for a tap: the editor shows them only in the On tap section.
    public static func isTapField(_ key: String) -> Bool { key.hasPrefix(fieldPrefix) }

    /// Apple's apps that the catalog opens; listed with `AppLink.apple`.
    public static var systemApps: [Capability] {
        ["camera.open", "qr.scan", "calendar.open", "clock.open", "alarm.open", "reminders.open", "weather.open", "media.open", "health.open"]
            .compactMap { Capabilities.action($0) }
    }

    /// The other actions to offer: what iOS can do from this widget without a Shortcut (ADR-044), and
    /// "Run a Shortcut" for whoever wants one. An inline widget can only open the app, so
    /// actions the widget itself runs are left out there. Links are typed as "Another app or a link", and a
    /// task needs its own row.
    public static func actions(for family: SpecFamily) -> [Capability] {
        let system = Set(systemApps.map(\.id))
        return Capabilities.actions.filter { action in
            !["open.app", "open.url", "open.deeplink", "task.toggle", "state.run"].contains(action.id) && !system.contains(action.id)
                && (action.support(on: .ios) == .native || action.id == "shortcut.run")
                && !(family == .inline && NativeActions.widgetExtension.contains(action.id) && !MediaControl.isTransport(action.id))
        }
    }

    /// Sets the tap: an action, with its value when it takes one; nil opens Widget Studio.
    public static func set(_ id: String?, value: String? = nil, in design: inout SavedDesign) {
        if let existing = button(in: design.spec) { design.spec.layers.remove(at: existing.index) }
        guard let id, let capability = Capabilities.action(id) else { return }
        var arg: String?
        if let kind = capability.argFieldKind {
            let key = fieldPrefix + kind.rawValue
            if design.spec.field(key) == nil {
                design.spec.fields.append(FieldSpec(key: key, type: kind, label: capability.title, default: nil))
            }
            design.fieldValues[key] = value.map { .plain($0) }
            arg = "{{field.\(key)}}"
        }
        insert(ButtonLayer(action: ButtonLayer.Action(rawValue: id), arg: arg), in: &design.spec)
    }

    /// Adds a full-canvas button under the other buttons and over the drawing.
    static func insert(_ button: ButtonLayer, in spec: inout WidgetSpec) {
        let frame = Frame(x: 0, y: 0, w: Double(spec.canvas.width), h: Double(spec.canvas.height))
        let first = spec.layers.firstIndex { if case .button = $0.content { true } else { false } }
        spec.layers.insert(Layer(frame: frame, content: .button(button)), at: first ?? spec.layers.endIndex)
    }

    /// The URL the system opens for a tap outside any smaller button.
    public static func url(for spec: WidgetSpec, context: RenderContext) -> URL? {
        if let tap = button(in: spec)?.button { return link(for: tap, resolver: BindingResolver(spec: spec, context: context)) }
        // A widget can't read the compass: a tap opens the live Qibla compass in the app.
        return DataRequirements.showsQibla(spec) ? URL(string: "widgetstudio://qibla") : nil
    }

    /// `widgetstudio://action/<action>?arg=<value>&spec=<id>`
    static func link(for button: ButtonLayer, resolver: BindingResolver) -> URL? {
        var components = URLComponents()
        components.scheme = "widgetstudio"
        components.host = "action"
        components.path = "/" + button.action.rawValue
        var items = [URLQueryItem(name: "spec", value: resolver.spec.id)]
        if let arg = button.arg { items.append(URLQueryItem(name: "arg", value: resolver.render(arg))) }
        components.queryItems = items
        return components.url
    }
}

/// Well-known apps by their URL schemes. iOS doesn't let an app list the installed ones; opening one that
/// isn't installed shows a hint. Any other app works with a link typed by the user.
public struct AppLink: Sendable, Equatable, Identifiable {
    public var id: String { url }
    public let name: String
    public let url: String
    private let arabic: String?

    init(_ name: String, _ url: String, ar arabic: String? = nil) {
        self.name = name
        self.url = url
        self.arabic = arabic
    }

    public func title(language: String) -> String {
        language.hasPrefix("ar") ? arabic ?? name : name
    }

    public func matches(_ query: String) -> Bool {
        [name, arabic ?? ""].contains { $0.lowercased().contains(query.lowercased()) }
    }

    public static let all = others + apple

    public static let others: [AppLink] = [
        AppLink("WhatsApp", "whatsapp://"), AppLink("Instagram", "instagram://"), AppLink("YouTube", "youtube://"),
        AppLink("TikTok", "snssdk1233://"), AppLink("Facebook", "fb://"), AppLink("Messenger", "fb-messenger://"),
        AppLink("Snapchat", "snapchat://"), AppLink("Telegram", "tg://"), AppLink("X", "twitter://"),
        AppLink("Spotify", "spotify://"), AppLink("Netflix", "nflx://"), AppLink("ChatGPT", "chatgpt://"),
        AppLink("Claude", "claude://"), AppLink("Gmail", "googlegmail://"), AppLink("Google Maps", "comgooglemaps://"),
        AppLink("Chrome", "googlechrome://"),
    ]

    /// Apple's apps without a catalog action of their own (the others are `WidgetTap.systemApps`).
    public static let apple: [AppLink] = [
        AppLink("Photos", "photos-redirect://", ar: "الصور"), AppLink("Messages", "messages://", ar: "الرسائل"),
        AppLink("Notes", "mobilenotes://", ar: "الملاحظات"), AppLink("Apple Maps", "maps://", ar: "خرائط Apple"),
        AppLink("Mail", "message://", ar: "البريد"), AppLink("FaceTime", "facetime://", ar: "فيس تايم"),
        AppLink("Contacts", "contacts://", ar: "جهات الاتصال"), AppLink("Files", "shareddocuments://", ar: "الملفات"),
        AppLink("Wallet", "shoebox://", ar: "المحفظة"), AppLink("Calculator", "calc://", ar: "الحاسبة"),
        AppLink("App Store", "itms-apps://itunes.apple.com"), AppLink("Voice Memos", "voicememos://", ar: "المذكرات الصوتية"),
        AppLink("Translate", "translate://", ar: "الترجمة"), AppLink("Find My", "findmy://", ar: "تحديد الموقع"),
        AppLink("Home", "com.apple.home://", ar: "المنزل"), AppLink("Fitness", "activitytoday://", ar: "اللياقة"),
        AppLink("Podcasts", "podcasts://", ar: "بودكاست"), AppLink("Books", "ibooks://", ar: "الكتب"),
        AppLink("TV", "videos://"), AppLink("Stocks", "stocks://", ar: "الأسهم"),
        AppLink("Shortcuts", "shortcuts://", ar: "الاختصارات"),
    ]

    public static func named(_ url: String) -> AppLink? { all.first { $0.url == url } }

    /// A link to an app or a page: any scheme but the ones that could read files or run code.
    public static func isAllowed(_ text: String) -> Bool {
        guard let scheme = URL(string: text)?.scheme?.lowercased() else { return false }
        return !["file", "javascript", "data"].contains(scheme)
    }
}
