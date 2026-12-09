import Foundation

/// ADR-032: color palettes for a whole design (`Resources/Spec/palettes.json`, shared with
/// Android). Applying one sets the design's theme and its token colors.
public struct Palette: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: LocalizedText
    public var theme: SpecTheme
    public var colors: [String: String]

    public static let all: [Palette] = {
        struct File: Codable { var palettes: [Palette] }
        guard let url = Bundle.module.url(forResource: "palettes", withExtension: "json", subdirectory: "Spec"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.palettes
    }()
}

public extension SavedDesign {
    /// The design with `palette`'s theme and colors (other color overrides are dropped).
    func applying(_ palette: Palette) -> SavedDesign {
        var design = self
        design.theme = palette.theme
        design.colors = palette.colors
        return design
    }

    /// The palette the design uses now, if it matches one exactly.
    var palette: Palette? {
        Palette.all.first { $0.theme == theme && $0.colors == colors }
    }
}
