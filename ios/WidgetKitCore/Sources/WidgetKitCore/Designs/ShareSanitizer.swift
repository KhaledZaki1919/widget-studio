import Foundation

/// What leaves the phone when a design is shared (ADR-048): a cleaned copy. Links, phone numbers, Shortcuts and
/// apps become empty fields the recipient fills in; secrets are always removed; contact details and photos go
/// only if the sender says so. Live bindings stay bindings, and no reading of this phone is ever written.
public enum ShareSanitizer {
    public struct Options: Sendable, Equatable {
        public var includePhotos = false
        public var keepContacts = false

        public init(includePhotos: Bool = false, keepContacts: Bool = false) {
            self.includePhotos = includePhotos
            self.keepContacts = keepContacts
        }
    }

    /// What the sender should know before sending.
    public struct Review: Sendable, Equatable {
        /// Fields whose link, number, Shortcut or app was taken out.
        public var cleared: [LocalizedText] = []
        /// Emails, phone numbers and coordinates found in the texts.
        public var contacts: [String] = []
        /// API keys and similar, always removed.
        public var removedSecrets = 0
        /// The user's own words that the recipient will read.
        public var texts: [String] = []
        public var hasPhoto = false
        public var logos = 0

        public var hasPictures: Bool { hasPhoto || logos > 0 }
    }

    public static let mask = "•••"
    /// Actions whose value is a place outside the widget.
    private static let targetActions: Set<String> = ["open.url", "open.deeplink", "app.launch", "call.dial", "message.open", "shortcut.run"]
    private static let targetFields: Set<FieldSpec.Kind> = [.url, .shortcut, .app]

    public static func sanitize(_ design: SavedDesign, hasPhoto: Bool, options: Options = Options()) -> (design: SavedDesign, review: Review) {
        var review = Review()
        review.hasPhoto = hasPhoto
        review.logos = design.logos?.count ?? 0
        let (clean, cleared) = clearTargets(design)
        var copy = clean
        review.cleared = cleared
        copy.logos = options.includePhotos ? design.logos : nil
        copy.imageFile = nil
        copy.shelf = nil
        copy.spec.decorative = nil
        for key in (copy.parked ?? [:]).keys { copy.parked?[key]?.decorative = nil }

        var texts = Texts(keepContacts: options.keepContacts)
        copy.name = texts.clean(copy.name.replacingOccurrences(of: "\n", with: " "))
        copy.fieldValues = copy.fieldValues.mapValues { texts.clean($0) }
        copy.spec = texts.clean(copy.spec)
        copy.parked = copy.parked?.mapValues { texts.clean($0) }
        for value in copy.fieldValues.sorted(by: { $0.key < $1.key }).filter({ field in
            [.text, .city].contains(copy.spec.field(field.key)?.type ?? .number)
        }) { review.texts += value.value.allValues.filter { !$0.isEmpty } }
        review.texts = review.texts.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        review.contacts = texts.contacts
        review.removedSecrets = texts.secrets
        return (copy, review)
    }

    /// Only the targets: also run on what arrives, so a received button does nothing until the recipient sets it.
    /// Returns the labels of the fields that lost a value.
    public static func clearTargets(_ design: SavedDesign) -> (design: SavedDesign, cleared: [LocalizedText]) {
        var copy = design
        var cleared: [LocalizedText] = []
        var keys = Set<String>()
        // The catalog's own defaults (a tile's "Wi-Fi" Shortcut) aren't private; anything else is.
        let original = TemplateLibrary.template(id: design.templateID)
        func clear(_ spec: WidgetSpec) -> WidgetSpec {
            var spec = spec
            spec = mapButtons(spec) { button, fields in
                guard let arg = button.arg, !arg.isEmpty else { return }
                let action = button.action.rawValue
                if let raw = Bindings.soleBinding(arg), case .field(let key)? = Bindings.Name(raw) {
                    if targetActions.contains(action) { keys.insert(key) }
                } else if targetActions.contains(action) {
                    // A number or app written into the button becomes a field the recipient can fill.
                    let key = "target_" + action.replacingOccurrences(of: ".", with: "_")
                    let title = Capabilities.action(action)?.title ?? .localized(en: "Action", ar: "إجراء")
                    let kind = Capabilities.action(action)?.argFieldKind ?? .text
                    if !fields.contains(where: { $0.key == key }) { fields.append(FieldSpec(key: key, type: kind, label: title)) }
                    if !cleared.contains(title) { cleared.append(title) }
                    button.arg = "{{field.\(key)}}"
                } else if action.hasPrefix("media.") {
                    button.arg = nil
                }
            }
            for field in spec.fields where targetFields.contains(field.type) { keys.insert(field.key) }
            for index in spec.fields.indices where keys.contains(spec.fields[index].key) {
                let field = spec.fields[index]
                if let value = field.default, value.allValues.contains(where: { !$0.isEmpty }), original?.field(field.key)?.default != value {
                    spec.fields[index].default = nil
                    if !cleared.contains(field.label) { cleared.append(field.label) }
                }
            }
            return spec
        }
        copy.spec = clear(copy.spec)
        copy.parked = copy.parked?.mapValues(clear)
        for key in keys {
            guard let value = copy.fieldValues.removeValue(forKey: key), value.allValues.contains(where: { !$0.isEmpty }) else { continue }
            let label = copy.spec.field(key)?.label ?? .plain(key)
            if !cleared.contains(label) { cleared.append(label) }
        }
        return (copy, cleared)
    }

    /// Fields the recipient must fill before the design's buttons and links work.
    public static func needsSetup(_ design: SavedDesign) -> [FieldSpec] {
        var keys = Set(design.spec.fields.filter { targetFields.contains($0.type) }.map(\.key))
        _ = mapButtons(design.spec) { button, _ in
            if targetActions.contains(button.action.rawValue), let raw = button.arg.flatMap(Bindings.soleBinding),
               case .field(let key)? = Bindings.Name(raw) { keys.insert(key) }
        }
        return design.spec.fields.filter { field in
            keys.contains(field.key) && (DesignEditing.value(of: field.key, in: design)?.allValues.allSatisfy(\.isEmpty) ?? true)
        }
    }

    private static func mapButtons(_ spec: WidgetSpec, _ change: (inout ButtonLayer, inout [FieldSpec]) -> Void) -> WidgetSpec {
        var spec = spec
        var fields = spec.fields
        func map(_ layers: inout [Layer]) {
            for index in layers.indices {
                guard case .button(var button) = layers[index].content else { continue }
                change(&button, &fields)
                layers[index].content = .button(button)
            }
        }
        map(&spec.layers)
        for key in (spec.sizes ?? [:]).keys.sorted() {
            guard var layout = spec.sizes?[key] else { continue }
            map(&layout.layers)
            spec.sizes?[key] = layout
        }
        spec.fields = fields
        return spec
    }

    // MARK: Texts

    /// Finds secrets and contact details in every text a spec holds, hidden layers and other sizes included.
    private struct Texts {
        let keepContacts: Bool
        var contacts: [String] = []
        var secrets = 0

        private static let secretPattern = #"\b(?:sk|pk|rk|gsk|nvapi|ghp|gho|github_pat|xox[abprs]|AKIA|AIza|Bearer)[-_ ]?[A-Za-z0-9_\-]{12,}"#
            + #"|\b(?=[A-Za-z0-9_\-]*[A-Za-z])(?=[A-Za-z0-9_\-]*\d)[A-Za-z0-9_\-]{32,}"#
        private static let contactPatterns = [
            #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#,
            // Coordinates before phones: both are digits and separators.
            #"-?\d{1,3}\.\d{3,}\s*[,،]\s*-?\d{1,3}\.\d{3,}"#,
            #"(?<![\w#.:\-])(?:\+|00)?[\d٠-٩][\d٠-٩ ().\-]{6,}[\d٠-٩](?![\w:.])"#,
        ]
        /// Keys whose strings people read; the rest are colors, bindings and numbers.
        private static let readable: Set<String> = ["value", "en", "ar", "default", "label", "labels", "title", "subtitle", "detail", "detail2", "text", "name"]

        mutating func clean(_ text: LocalizedText) -> LocalizedText {
            switch text {
            case .plain(let value): .plain(clean(value))
            case .localized(let en, let ar): .localized(en: clean(en), ar: clean(ar))
            }
        }

        mutating func clean(_ text: String) -> String {
            guard !text.hasPrefix("#"), !text.hasPrefix("@") else { return text }
            var result = text
            for match in Self.matches(Self.secretPattern, in: result).reversed() {
                result.replaceSubrange(match, with: ShareSanitizer.mask)
                secrets += 1
            }
            for pattern in Self.contactPatterns {
                for match in Self.matches(pattern, in: result).reversed() {
                    let found = String(result[match])
                    guard found.range(of: #"^\d{4}-\d{2}-\d{2}"#, options: .regularExpression) == nil else { continue }
                    if !contacts.contains(found) { contacts.append(found) }
                    if !keepContacts { result.replaceSubrange(match, with: ShareSanitizer.mask) }
                }
            }
            return result
        }

        mutating func clean(_ spec: WidgetSpec) -> WidgetSpec {
            guard let data = try? JSONEncoder().encode(spec), let json = try? JSONDecoder().decode(JSONValue.self, from: data) else { return spec }
            let cleaned = walk(json, key: "")
            guard cleaned != json, let bytes = try? JSONEncoder().encode(cleaned) else { return spec }
            return (try? JSONDecoder().decode(WidgetSpec.self, from: bytes)) ?? spec
        }

        private mutating func walk(_ value: JSONValue, key: String) -> JSONValue {
            switch value {
            case .string(let text): return Self.readable.contains(key) ? .string(clean(text)) : value
            case .array(let items):
                var result: [JSONValue] = []
                for item in items { result.append(walk(item, key: key)) }
                return .array(result)
            case .object(let object):
                var result = object
                for (name, item) in object.sorted(by: { $0.key < $1.key }) { result[name] = walk(item, key: name) }
                return .object(result)
            default: return value
            }
        }

        private static func matches(_ pattern: String, in text: String) -> [Range<String.Index>] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
            return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
        }
    }
}
