import CoreGraphics
import Foundation
import ImageIO

/// A variable that was taken out of a design: what it was and what it was called.
public struct ShelvedVariable: Codable, Sendable, Equatable {
    public var variable: StateVariable
    public var name: LocalizedText
}

/// A template the user customized and saved (M3, ADR-015): a copy of the template spec at save
/// time (later template updates don't change it), the user's field values, theme and color
/// overrides, and the processed photo's file in `SharedStore`.
public struct SavedDesign: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// Only set by an explicit linked copy. The local group survives deletion of its first design.
    public internal(set) var linkedStateID: String?
    public var stateScope: String { linkedStateID ?? id }
    public var templateID: String
    public var spec: WidgetSpec
    /// Field key → value; text, city and similar fields may hold `{en, ar}`.
    public var fieldValues: [String: LocalizedText]
    /// nil = the template's own theme.
    public var theme: SpecTheme?
    /// Color token overrides (`accent`, `bg`, `fg`) → hex.
    public var colors: [String: String]
    /// File name of the processed photo in `SharedStore`'s images folder.
    public var imageFile: String?
    /// 12/24-hour clock for this design; nil = the Settings default (ADR-017).
    public var clockFormat: ClockFormat?
    /// How often its widgets ask for new data (ADR-068); nil = smart.
    public var refresh: RefreshMode?
    /// Layouts of the screens this design is not on now (ADR-042): `home`, or a Lock Screen family.
    public var parked: [String: WidgetSpec]?
    /// The user's own logo pictures by `app` field key: small PNGs, kept in the design itself so
    /// duplicates, the bin and backups carry them (ADR-042).
    public var logos: [String: Data]?
    /// Variables taken out in the editor (ADR-062). Their saved days stay in the store under the same key, so putting one
    /// back brings them back. Never shared.
    public var shelf: [ShelvedVariable]?
    public var created: Date
    public var updated: Date

    /// Tokens the editor lets the user override.
    /// `outer`: around a circle or capsule card, and the wallpaper color behind floating designs (ADR-024).
    public static let editableColors = ["accent", "bg", "fg", "muted", "outer"]
    public static let maxNameLength = 60

    public init(id: String = UUID().uuidString, name: String, template: WidgetSpec, fieldValues: [String: LocalizedText] = [:],
                theme: SpecTheme? = nil, colors: [String: String] = [:], imageFile: String? = nil, now: Date = .now) {
        self.id = id
        self.name = name
        templateID = template.id
        spec = template
        self.fieldValues = fieldValues
        self.theme = theme
        self.colors = colors
        self.imageFile = imageFile
        created = now
        updated = now
    }

    /// A new design from a template, named after it in `language`. Field values start empty:
    /// the renderer falls back to each field's default until the user edits it.
    public static func new(from template: WidgetSpec, language: String, now: Date = .now) -> SavedDesign {
        SavedDesign(name: template.name.resolved(language: language), template: template, now: now)
    }

    /// The design's theme: the user's choice, else the template's.
    public var effectiveTheme: SpecTheme { theme ?? spec.theme }

    /// Everything a renderer needs for this design.
    /// `defaultClock` is the Settings default used when the design has no clock choice.
    public func renderContext(date: Date = .now, language: String, data: DataSnapshot, image: CGImage? = nil,
                              defaultClock: ClockFormat = .device) -> RenderContext {
        var context = RenderContext(date: date, language: language, fieldValues: fieldValues, data: data, userImage: image)
        // An image layer asks for `app.<field key>.icon`.
        for (key, data) in logos ?? [:] { context.images["app.\(key).icon"] = Self.picture(data) }
        context.stateScope = stateScope
        context.theme = theme
        context.tokenOverrides = colors
        context.uses24Hour = (clockFormat ?? defaultClock).uses24Hour()
        return context
    }

    /// Longest side of a stored logo, in pixels.
    public static let logoSide = 160

    static func picture(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// A picked picture as a stored logo: at most `logoSide` pixels, PNG (keeps transparency).
    public static func logoData(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: logoSide,
              ] as [CFString: Any] as CFDictionary) else { return nil }
        return SharedStore.encode(small, lossless: true)
    }

    /// The image layer the photo is processed for (size, mask, filter), if the template has one.
    public var imageLayer: (frame: Frame, layer: ImageLayer)? {
        for layer in spec.layers {
            if case .image(let image) = layer.content, image.source == "user_image" { return (layer.frame, image) }
        }
        return nil
    }
}

extension SavedDesign {
    /// Read-time compatibility for the original static Music Card. Preserve the saved ID, custom
    /// styling and layout. Never take over a user's link, photo, text override or custom Shortcut.
    func upgradingMusicCard() -> SavedDesign {
        guard templateID == "mono.music.card", spec.id == templateID, spec.family == .small,
              fieldValues.isEmpty, imageFile == nil, spec.layers.count == 6, spec.sizes == nil,
              spec.fields.map(\.key) == ["cover", "title", "artist", "url"],
              spec.field("title")?.default?.resolved(language: "en") == "Song title",
              spec.field("artist")?.default?.resolved(language: "en") == "Artist",
              spec.field("url")?.default == nil else { return self }
        let layers = spec.layers
        guard case .image(var cover) = layers[0].content, cover.source == "user_image",
              case .shape = layers[1].content,
              case .icon(var symbol) = layers[2].content, symbol.symbol == "play.fill",
              case .text(var title) = layers[3].content, title.value == "{{field.title}}",
              case .text(var artist) = layers[4].content, artist.value == "{{field.artist}}",
              case .button(let link) = layers[5].content, link.action == .openURL, link.arg == "{{field.url}}" else { return self }
        var upgraded = self
        cover.source = "{{media.artwork}}"
        symbol.symbol = "{{media.symbol}}"
        title.value = "{{media.title}}"
        artist.value = "{{media.artist}}"
        upgraded.spec.fields = []
        upgraded.spec.refresh = .minute
        upgraded.spec.layers[0].content = .image(cover)
        upgraded.spec.layers[2].content = .icon(symbol)
        upgraded.spec.layers[3].content = .text(title)
        upgraded.spec.layers[4].content = .text(artist)
        upgraded.spec.layers[5].content = .button(ButtonLayer(action: .init(rawValue: "media.playPause")))
        return upgraded
    }
}
