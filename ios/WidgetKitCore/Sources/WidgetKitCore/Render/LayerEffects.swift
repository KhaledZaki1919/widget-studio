import SwiftUI

/// ADR-032: a layer's shadow, blur and blend mode, scaled with the canvas. In accented and
/// Lock Screen rendering (ADR-023, ADR-031) shadows and blurs are dropped: one tint has no
/// depth, and a blurred fill turns into a gray block.
struct LayerEffectsModifier: ViewModifier {
    let layer: Layer
    let scale: CGFloat
    @Environment(\.specAccented) private var accented

    func body(content: Content) -> some View {
        content
            .blur(radius: accented ? 0 : CGFloat(min(max(layer.blur ?? 0, 0), 30)) * scale)
            .shadow(color: shadowColor, radius: CGFloat(layer.shadow?.radius ?? 0) * scale,
                    x: CGFloat(layer.shadow?.x ?? 0) * scale, y: CGFloat(layer.shadow?.y ?? 0) * scale)
            .blendMode(Self.mode(layer.blend))
    }

    private var shadowColor: Color {
        guard let shadow = layer.shadow, !accented else { return .clear }
        return Color(hex: shadow.color)
    }

    static func mode(_ name: BlendName?) -> BlendMode {
        switch name ?? .normal {
        case .normal: .normal
        case .multiply: .multiply
        case .screen: .screen
        case .overlay: .overlay
        case .darken: .darken
        case .lighten: .lighten
        case .difference: .difference
        case .plusLighter: .plusLighter
        }
    }
}
