import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import WidgetKitCore

/// ADR-036: share one design as a file (with its photo), a picture of the widget, or a QR code
/// another phone scans from a photo or screenshot (Settings → Backup and sharing).
struct ShareDesignView: View {
    @Environment(DesignsModel.self) private var designs
    @Environment(LiveDataModel.self) private var live
    @Environment(\.dismiss) private var dismiss
    let design: SavedDesign
    let language: String

    @State private var file: URL?
    @State private var picture: URL?
    @State private var qr: UIImage?
    @State private var qrTooBig = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    DesignPreview(design: design, image: designs.image(for: design), language: language)
                        .frame(maxHeight: 180)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
                Section {
                    if let file {
                        ShareLink(item: file) { Label("share.file", systemImage: "doc") }
                            .accessibilityIdentifier("ax.share.file")
                    }
                    if let picture {
                        ShareLink(item: picture) { Label("share.picture", systemImage: "photo") }
                            .accessibilityIdentifier("ax.share.picture")
                    }
                } footer: {
                    Text("share.file.footer")
                }
                Section {
                    if let qr {
                        Image(uiImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 240)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel(Text("share.qr"))
                        ShareLink(item: Image(uiImage: qr), preview: SharePreview(Text(verbatim: design.name), image: Image(uiImage: qr))) {
                            Label("share.qr.send", systemImage: "qrcode")
                        }
                    } else if qrTooBig {
                        Text("share.qr.tooBig").foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                    }
                } header: {
                    Text("share.qr")
                } footer: {
                    Text("share.qr.footer")
                }
            }
            .navigationTitle(Text(verbatim: design.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.done") { dismiss() }
                }
            }
            .task { prepare() }
        }
    }

    private func prepare() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("share", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = Self.fileName(design.name)
        let image = design.imageFile.flatMap { designs.store.imageData(named: $0) }
        let fileURL = folder.appendingPathComponent(base + ".widgetstudio")
        if (try? DesignSharing.encode(design, image: image).write(to: fileURL)) != nil { file = fileURL }
        if let png = renderPicture() {
            let pictureURL = folder.appendingPathComponent(base + ".png")
            if (try? png.write(to: pictureURL)) != nil { picture = pictureURL }
        }
        if let text = try? DesignSharing.qrText(design) {
            qr = Self.qrImage(text)
        } else {
            qrTooBig = true
        }
    }

    /// The widget at 3× its point size, like a home screen screenshot.
    @MainActor
    private func renderPicture() -> Data? {
        let canvas = design.spec.family.canvas
        let context = design.renderContext(date: .now, language: language, data: live.snapshot(now: .now),
                                           image: designs.image(for: design), defaultClock: live.settings.clockFormat)
        let view = SpecView(spec: design.spec, context: context)
            .frame(width: canvas.width, height: canvas.height)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        return renderer.uiImage?.pngData()
    }

    static func qrImage(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }

    /// A file name without characters Files or chat apps reject.
    static func fileName(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined().trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "widget" : String(cleaned.prefix(40))
    }
}
