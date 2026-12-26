import CoreGraphics
import SwiftUI
import UIKit
import WidgetKitCore

/// Everything one share needs, made once from one cleaned copy of the design (ADR-048), so the file, the preview and
/// the code can't disagree.
struct SharePackage {
    let design: SavedDesign
    let folder: URL
    let file: URL
    /// The preview with its QR code in one picture; nil when no scannable code could be made.
    let card: URL?
    /// The widget alone.
    let picture: URL?
    let mode: WidgetQR.Mode?
    let review: ShareSanitizer.Review
    let missesPhoto: Bool

    func remove() { try? FileManager.default.removeItem(at: folder) }

    private static var root: URL { FileManager.default.temporaryDirectory.appendingPathComponent("share", isDirectory: true) }

    /// Leftovers of shares the app was closed during.
    static func removeLeftovers() { try? FileManager.default.removeItem(at: root) }

    static func newFolder() throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @MainActor
    static func make(_ design: SavedDesign, photo: Data?, options: ShareSanitizer.Options, language: String) async throws -> SharePackage {
        let (clean, review) = ShareSanitizer.sanitize(design, hasPhoto: photo != nil && design.imageLayer != nil, options: options)
        let picture = options.includePhotos ? photo.flatMap(ImportCandidate.cleanPhoto) : nil
        let data = DesignSharing.encode(clean, image: picture)
        let folder = try newFolder()
        let base = ShareDesignView.fileName(clean.name)
        let file = folder.appendingPathComponent(base + "." + DesignSharing.designExtension)
        try data.write(to: file, options: .atomic)
        let preview = ShareCard.widget(clean, photo: picture.flatMap { QRCodeImage.upright($0) }, language: language)
        var pictureURL: URL?
        if let png = preview.flatMap({ UIImage(cgImage: $0).pngData() }) {
            let url = folder.appendingPathComponent(base + "-preview.png")
            try png.write(to: url, options: .atomic)
            pictureURL = url
        }
        let misses = clean.imageLayer != nil && picture == nil
        var card: (URL, WidgetQR.Mode)?
        if let payload = try? WidgetQR.payload(for: clean, file: data), let preview,
           let png = ShareCard.compose(widget: preview, name: clean.name, payload: payload, language: language) {
            // Offered only when the finished picture gives back this very design.
            let isGood = await Task.detached(priority: .userInitiated) {
                guard QRCodeImage.isReadable(payload.text, in: png), let read = try? WidgetQR.read(payload.text) else { return false }
                switch read {
                case .design(let back): return DesignSharing.fingerprint(back) == DesignSharing.fingerprint(clean)
                case .file(let reference): return reference.matches(data)
                }
            }.value
            if isGood {
                let url = folder.appendingPathComponent(base + ".png")
                try png.write(to: url, options: .atomic)
                card = (url, payload.mode)
            }
        }
        return SharePackage(design: clean, folder: folder, file: file, card: card?.0, picture: pictureURL, mode: card?.1, review: review, missesPhoto: misses)
    }
}

/// The picture that is sent: the widget, whole and at its real shape, and below it the code in its own white area.
enum ShareCard {
    static let width = 1_440

    /// Example values, never this phone's: weather, battery, health, tasks and music come from `DataSnapshot.sample`.
    @MainActor
    static func widget(_ design: SavedDesign, photo: CGImage?, language: String) -> CGImage? {
        let date = Calendar.current.date(bySettingHour: 10, minute: 9, second: 0, of: .now) ?? .now
        var context = design.renderContext(date: date, language: language, data: .sample(now: date), image: photo, defaultClock: .device)
        context.freezesLiveText = true
        let family = design.spec.family
        let canvas = family.canvas
        let shape = RoundedRectangle(cornerRadius: family == .circular ? 1_000 : family == .inline ? 0 : 22, style: .continuous)
        let view = Group {
            if family == .inline {
                InlineSpecView(spec: design.spec, context: context).foregroundStyle(.white)
            } else {
                SpecView(spec: design.spec, context: context, drawsBackground: !family.isLockScreen)
            }
        }
        .environment(\.specActionButton) { _, _ in AnyView(Color.clear) }
        .frame(width: canvas.width, height: canvas.height)
        .background(family.isLockScreen ? Color.black : .clear)
        .clipShape(shape)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        return renderer.cgImage
    }

    @MainActor
    static func compose(widget: CGImage, name: String, payload: WidgetQR.Payload, language: String) -> Data? {
        guard let code = QRCodeImage.image(payload.text, side: width - 120),
              let top = render(Top(widget: widget, name: name)),
              let bottom = render(Bottom(needsFile: payload.mode == .file, language: language)) else { return nil }
        let gap = 48
        let height = top.height + code.height + gap + bottom.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0.03, green: 0.03, blue: 0.035, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Whole-pixel positions keep every module sharp.
        context.draw(bottom, in: CGRect(x: 0, y: 0, width: bottom.width, height: bottom.height))
        context.draw(code, in: CGRect(x: (width - code.width) / 2, y: bottom.height + gap, width: code.width, height: code.height))
        context.draw(top, in: CGRect(x: 0, y: bottom.height + gap + code.height, width: top.width, height: top.height))
        return context.makeImage().flatMap { UIImage(cgImage: $0).pngData() }
    }

    @MainActor
    private static func render(_ view: some View) -> CGImage? {
        let renderer = ImageRenderer(content: view.frame(width: CGFloat(width) / 3).environment(\.colorScheme, .dark))
        renderer.scale = 3
        return renderer.cgImage
    }

    private struct Top: View {
        let widget: CGImage
        let name: String

        var body: some View {
            VStack(spacing: 18) {
                HStack(spacing: 8) {
                    LogoMark(onDark: true).frame(width: 34, height: 34)
                    Text(verbatim: "Widget Studio").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                }
                .environment(\.layoutDirection, .leftToRight)
                Image(decorative: widget, scale: 3)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 400, maxHeight: 330)
                Text(verbatim: name).font(.system(size: 22, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
            }
            .padding(.horizontal, 24)
            .padding(.top, 26)
            .padding(.bottom, 22)
        }
    }

    private struct Bottom: View {
        let needsFile: Bool
        let language: String

        var body: some View {
            Text(needsFile ? "qr.card.file" : "qr.card.scan")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color(white: 0.8))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
                .environment(\.locale, Locale(identifier: language))
        }
    }
}

/// The system share sheet with several attachments at once, and "Save to Files" for them.
@MainActor
enum SystemShare {
    private final class Export: NSObject, UIDocumentPickerDelegate {}
    private static let export = Export()

    /// `items` go together, in one sheet. `finished` runs when it closes, sent or not.
    static func present(_ items: [URL], finished: @escaping () -> Void = {}) {
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, _, _, _ in finished() }
        guard let top = DocumentPicker.topController() else { return finished() }
        sheet.popoverPresentationController?.sourceView = top.view
        top.present(sheet, animated: true)
    }

    static func saveToFiles(_ items: [URL]) {
        let picker = UIDocumentPickerViewController(forExporting: items, asCopy: true)
        picker.delegate = export
        DocumentPicker.topController()?.present(picker, animated: true)
    }
}
