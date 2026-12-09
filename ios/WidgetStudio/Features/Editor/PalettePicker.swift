import SwiftUI
import WidgetKitCore

/// ADR-032: one tap gives the whole design a palette (theme and token colors).
struct PalettePicker: View {
    @Bindable var model: EditorModel
    private let language = RenderContext.preferredLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("editor.palette")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Palette.all) { palette in
                        let selected = model.design.palette == palette
                        Button {
                            model.commitStep()
                            model.design = model.design.applying(palette)
                        } label: {
                            VStack(spacing: 4) {
                                swatch(palette)
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Color.accentColor : .clear, lineWidth: 3))
                                Text(verbatim: palette.name.resolved(language: language))
                                    .font(.caption2)
                                    .lineLimit(1)
                            }
                            .frame(width: 64)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: palette.name.resolved(language: language)))
                        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                        .accessibilityIdentifier("ax.editor.palette.\(palette.id)")
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func swatch(_ palette: Palette) -> some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(Color(hex: palette.colors["bg"] ?? "#000000"))
            .frame(width: 56, height: 40)
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 3) {
                    Circle().fill(Color(hex: palette.colors["fg"] ?? "#FFFFFF")).frame(width: 10, height: 10)
                    Circle().fill(Color(hex: palette.colors["accent"] ?? "#E2231A")).frame(width: 10, height: 10)
                    Circle().fill(Color(hex: palette.colors["muted"] ?? "#888888")).frame(width: 10, height: 10)
                }
                .padding(6)
            }
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.3), lineWidth: 1))
    }
}
