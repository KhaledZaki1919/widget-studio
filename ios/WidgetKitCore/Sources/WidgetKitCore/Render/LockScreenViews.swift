import SwiftUI

/// ADR-031: the Lock Screen's inline widget shows only one line of text (and one leading
/// symbol); WidgetKit drops any other view. The line is the spec's first text layer whose `when`
/// holds, its symbol the first such icon layer.
public struct InlineSpecView: View {
    let spec: WidgetSpec
    let context: RenderContext

    public init(spec: WidgetSpec, context: RenderContext) {
        self.spec = spec
        self.context = context
    }

    public var body: some View {
        let parts = InlineSpecLine.make(spec: spec, context: context)
        if let symbol = parts.symbol.flatMap(IconRendering.symbol) {
            Label { Text(verbatim: parts.text) } icon: { Image(systemName: symbol) }
        } else {
            Text(verbatim: parts.text)
        }
    }
}

public enum InlineSpecLine {
    /// The text and symbol an inline widget shows for `spec`.
    public static func make(spec: WidgetSpec, context: RenderContext) -> (text: String, symbol: String?) {
        let resolver = BindingResolver(spec: spec, context: context)
        let visible = spec.allLayers.filter { $0.when.map(resolver.isSatisfied) ?? true }
        var text = ""
        var symbol: String?
        for layer in visible {
            switch layer.content {
            case .text(let layer) where text.isEmpty:
                let raw = layer.value.resolved(language: context.language)
                text = SpecText.cased(resolver.render(raw), layer.textCase, language: context.language)
            case .icon(let layer) where symbol == nil:
                let name = resolver.render(layer.symbol)
                symbol = name == BindingResolver.missing ? nil : name
            default:
                break
            }
        }
        return (text.isEmpty ? spec.name.resolved(language: context.language) : text, symbol)
    }
}
