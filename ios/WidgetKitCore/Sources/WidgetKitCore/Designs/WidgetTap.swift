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

    /// Actions to offer: what iOS can do from this widget. An inline widget can only open the app, so
    /// actions the widget itself runs are left out there. Links are typed as "Another app or a link", and a
    /// task needs its own row.
    public static func actions(for family: SpecFamily) -> [Capability] {
        Capabilities.actions.filter { action in
            !["open.app", "open.url", "open.deeplink", "task.toggle"].contains(action.id) && action.support(on: .ios) != .unsupported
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

    init(_ name: String, _ url: String) {
        self.name = name
        self.url = url
    }

    public static let all: [AppLink] = [
        AppLink("WhatsApp", "whatsapp://"), AppLink("Instagram", "instagram://"), AppLink("YouTube", "youtube://"),
        AppLink("TikTok", "snssdk1233://"), AppLink("Facebook", "fb://"), AppLink("Messenger", "fb-messenger://"),
        AppLink("Snapchat", "snapchat://"), AppLink("Telegram", "tg://"), AppLink("X", "twitter://"),
        AppLink("Spotify", "spotify://"), AppLink("Netflix", "nflx://"), AppLink("ChatGPT", "chatgpt://"),
        AppLink("Claude", "claude://"), AppLink("Gmail", "googlegmail://"), AppLink("Google Maps", "comgooglemaps://"),
        AppLink("Chrome", "googlechrome://"), AppLink("Apple Maps", "maps://"), AppLink("Mail", "message://"),
        AppLink("Notes", "mobilenotes://"), AppLink("Photos", "photos-redirect://"), AppLink("Files", "shareddocuments://"),
        AppLink("Shortcuts", "shortcuts://"),
    ]

    public static func named(_ url: String) -> AppLink? { all.first { $0.url == url } }

    /// A link to an app or a page: any scheme but the ones that could read files or run code.
    public static func isAllowed(_ text: String) -> Bool {
        guard let scheme = URL(string: text)?.scheme?.lowercased() else { return false }
        return !["file", "javascript", "data"].contains(scheme)
    }
}
