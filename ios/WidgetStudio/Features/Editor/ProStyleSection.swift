import SwiftUI
import WidgetKitCore

/// The editor's Pro styles (ADR-048): everyone can try them on the live preview, saving them needs Pro. Undo or
/// "Remove Pro styles" goes back, and every other edit stays.
struct ProStyleSection: View {
    @Environment(ProStore.self) private var pro
    @Bindable var model: EditorModel
    @State private var first = Color(red: 0.23, green: 0.04, blue: 0.07)
    @State private var second = Color(red: 0.76, green: 0.16, blue: 0.12)
    @State private var angle = 60.0
    private let language = RenderContext.preferredLanguage

    private static func design(of face: String) -> Font.Design {
        switch face {
        case "editorial": .serif
        case "soft": .rounded
        case "matrix": .monospaced
        default: .default
        }
    }

    var body: some View {
        Section {
            if !model.isLockScreen {
                row("pro.style.gradient") {
                    ForEach(ProStyle.gradients) { gradient in
                        chip(gradient.name, id: "gradient.\(gradient.id)") {
                            LinearGradient(colors: gradient.colors.map { Color(hex: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing)
                        } action: { model.apply(.gradient) { ProStyle.apply(gradient, to: $0) } }
                    }
                }
                DisclosureGroup("pro.style.gradient.custom") {
                    ColorPicker("pro.style.gradient.first", selection: $first, supportsOpacity: false)
                    ColorPicker("pro.style.gradient.second", selection: $second, supportsOpacity: false)
                    LabeledContent("pro.style.gradient.angle") { Slider(value: $angle, in: 0...180, step: 15).accessibilityValue(Text(verbatim: "\(Int(angle))°")) }
                    Button("pro.style.apply") {
                        let colors = [EditorModel.hex(first), EditorModel.hex(second)]
                        model.apply(.gradient) { ProStyle.background(colors: colors, angle: angle, in: $0) }
                    }
                }
            }
            row("pro.style.type") {
                ForEach(ProStyle.typefaces) { face in
                    chip(face.name, id: "type.\(face.id)") {
                        ZStack {
                            Color(uiColor: .tertiarySystemFill)
                            Text(verbatim: "12").font(.system(size: 20, weight: .bold, design: Self.design(of: face.id)))
                        }
                    } action: { model.apply(.typography) { ProStyle.apply(face, to: $0) } }
                }
            }
            LabeledContent("pro.style.depth") {
                Menu("pro.style.choose") {
                    ForEach(ProStyle.Depth.allCases) { depth in
                        Button(LocalizedStringKey(key: "pro.style.depth.\(depth.rawValue)")) { model.apply(.depth) { ProStyle.apply(depth, to: $0) } }
                    }
                }
                .accessibilityIdentifier("ax.editor.pro.depth")
            }
            LabeledContent("pro.style.layout") {
                HStack(spacing: 18) {
                    Button { model.apply(.layout) { ProStyle.space(by: 0.92, in: $0) } } label: { Image(systemName: "arrow.down.right.and.arrow.up.left") }
                        .accessibilityLabel(Text("pro.style.layout.tighter"))
                    Button { model.apply(.layout) { ProStyle.space(by: 1.08, in: $0) } } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        .accessibilityLabel(Text("pro.style.layout.wider"))
                }
                .buttonStyle(.borderless)
            }
            if !pro.membership.isPro, !model.pendingTools.isEmpty {
                Label("pro.style.previewing", systemImage: "eye").font(.footnote).accessibilityIdentifier("ax.editor.pro.previewing")
                Button("pro.style.remove") { model.removeProStyles() }.accessibilityIdentifier("ax.editor.pro.remove")
            }
        } header: {
            HStack { Text("pro.style.title"); ProBadge() }
        } footer: {
            Text("pro.style.footer")
        }
    }

    private func row<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 10) { content() }.padding(.vertical, 2) }
        }
    }

    private func chip<Swatch: View>(_ name: LocalizedText, id: String, @ViewBuilder swatch: () -> Swatch, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                swatch().frame(width: 60, height: 42).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(verbatim: name.resolved(language: language)).font(.caption2).lineLimit(1)
            }
            .frame(width: 68)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: name.resolved(language: language)))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("ax.editor.pro.\(id)")
    }
}
