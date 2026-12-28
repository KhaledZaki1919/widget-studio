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
        // Both pictures carry the design file itself, so either brings the design back (ADR-050).
        if let png = preview.flatMap({ UIImage(cgImage: $0).pngData() }).map({ DesignPicture.embed(data, in: $0) }) {
            let url = folder.appendingPathComponent(base + "-preview.png")
            try png.write(to: url, options: .atomic)
            pictureURL = url
        }
        let misses = clean.imageLayer != nil && picture == nil
        var card: (URL, WidgetQR.Mode)?
        // Several codes get a second try with the largest modules that fit before the card names the file instead (ADR-056).
        for (usesParts, prefersLargeCodes) in [(true, false), (true, true), (false, false)] where card == nil {
            guard let payload = try? WidgetQR.payload(for: clean, file: data, usesParts: usesParts), let preview,
                  !prefersLargeCodes || payload.mode == .parts,
                  let drawn = ShareCard.compose(widget: preview, name: clean.name, payload: payload, language: language,
                                                prefersLargeCodes: prefersLargeCodes) else { continue }
            let png = DesignPicture.embed(data, in: drawn)
            // Offered only when the finished picture gives back this very design.
            let isGood = await Task.detached(priority: .userInitiated) {
                guard QRCodeImage.isReadable(payload.codes, in: png) else { return false }
                let read = WidgetQR.read(codes: payload.codes)
                if let back = read.items.first?.design { return DesignSharing.fingerprint(back) == DesignSharing.fingerprint(clean) }
                return read.file?.matches(data) == true && DesignPicture.file(in: png) == data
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

    /// The codes in rows, each in its own white area; more codes make a wider picture, so none gets smaller.
    private static func codes(_ texts: [String]) -> CGImage? {
        guard texts.count > 1 else { return texts.first.flatMap { QRCodeImage.image($0, side: width - 120) } }
        let images = texts.compactMap { QRCodeImage.image($0, side: 620, maxModule: 5) }
        guard images.count == texts.count, let cell = images.map(\.width).max() else { return nil }
        let (columns, gap) = (texts.count <= 4 ? 2 : texts.count <= 9 ? 3 : 4, 24)
        let rows = (texts.count + columns - 1) / columns
        let size = CGSize(width: columns * cell + (columns - 1) * gap, height: rows * cell + (rows - 1) * gap)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        for (index, image) in images.enumerated() {
            let (row, column) = (rows - 1 - index / columns, index % columns)
            context.draw(image, in: CGRect(x: column * (cell + gap), y: row * (cell + gap), width: image.width, height: image.height))
        }
        return context.makeImage()
    }

    @MainActor
    static func compose(widget: CGImage, name: String, payload: WidgetQR.Payload, language: String, prefersLargeCodes: Bool = false) -> Data? {
        guard let top = render(Top(widget: widget, name: name)),
              let bottom = render(Bottom(needsFile: payload.mode == .file, language: language)) else { return nil }
        if payload.mode == .parts, let compact = compactCard(texts: payload.codes, top: top, bottom: bottom, prefersLargeCodes: prefersLargeCodes) {
            return compact
        }
        guard let code = codes(payload.codes) else { return nil }
        let gap = 48
        let width = max(Self.width, code.width + 80)
        let height = top.height + code.height + gap + bottom.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0.03, green: 0.03, blue: 0.035, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Whole-pixel positions keep every module sharp.
        context.draw(bottom, in: CGRect(x: (width - bottom.width) / 2, y: 0, width: bottom.width, height: bottom.height))
        context.draw(code, in: CGRect(x: (width - code.width) / 2, y: bottom.height + gap, width: code.width, height: code.height))
        context.draw(top, in: CGRect(x: (width - top.width) / 2, y: bottom.height + gap + code.height, width: top.width, height: top.height))
        return context.makeImage().flatMap { UIImage(cgImage: $0).pngData() }
    }

    /// Several codes (ADR-056): the whole picture is at most 1,600 pixels on each side, the size chat apps keep, so no
    /// module shrinks on the way. Modules are whole pixels. From four pixels a module the flattest grid is taken and the
    /// preview gets the rest; `prefersLargeCodes` takes the largest modules instead.
    private static func compactCard(texts: [String], top: CGImage, bottom: CGImage, prefersLargeCodes: Bool) -> Data? {
        let side = 1_600, margin = 20, gap = 16, bottomHeight = 110, minimumTop = 300, enough = 4
        let codes = texts.compactMap { QRCodeImage.matrix($0, level: "L") }
        guard codes.count == texts.count, let modules = codes.map(\.width).max() else { return nil }
        let cellModules = modules + QRCodeImage.quietZone * 2
        let maxWidth = side - 2 * margin, maxHeight = side - minimumTop - bottomHeight - 2 * margin
        func gridHeight(rows: Int, scale: Int) -> Int { rows * scale * cellModules + (rows - 1) * gap }

        var columns = 0, scale = 0
        for candidate in 1...min(codes.count, 4) {
            let rows = (codes.count + candidate - 1) / candidate
            let cell = min((maxWidth - (candidate - 1) * gap) / candidate, (maxHeight - (rows - 1) * gap) / rows)
            let fits = cell / cellModules
            let (new, old) = prefersLargeCodes ? (fits, scale) : (min(fits, enough), min(scale, enough))
            let bestRows = columns > 0 ? (codes.count + columns - 1) / columns : 0
            let isFlatter = gridHeight(rows: rows, scale: fits) < gridHeight(rows: bestRows, scale: scale)
            if new > old || (new == old && fits > 0 && isFlatter) { (columns, scale) = (candidate, fits) }
        }
        guard columns > 0, scale >= 3 else { return nil }

        let rows = (codes.count + columns - 1) / columns
        let cell = scale * cellModules
        let grid = gridHeight(rows: rows, scale: scale)
        let topHeight = min(top.height, side - grid - bottomHeight - 2 * margin)
        let height = topHeight + grid + bottomHeight + 2 * margin
        guard let context = CGContext(data: nil, width: side, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0.03, green: 0.03, blue: 0.035, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: height))
        func drawFitted(_ image: CGImage, y: Int, availableHeight: Int) {
            let ratio = min(1, Double(maxWidth) / Double(image.width), Double(availableHeight) / Double(image.height))
            let (w, h) = (Int(Double(image.width) * ratio), Int(Double(image.height) * ratio))
            context.draw(image, in: CGRect(x: (side - w) / 2, y: y + (availableHeight - h) / 2, width: w, height: h))
        }
        context.interpolationQuality = .high
        drawFitted(bottom, y: 0, availableHeight: bottomHeight)
        drawFitted(top, y: height - topHeight, availableHeight: topHeight)

        // Each code in its own white cell, on whole pixels; a shorter last row is centered.
        context.interpolationQuality = .none
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        for (index, code) in codes.enumerated() {
            let row = index / columns
            let inRow = min(columns, codes.count - row * columns)
            let left = (side - inRow * cell - (inRow - 1) * gap) / 2
            let x = left + (index % columns) * (cell + gap)
            let y = bottomHeight + margin + (rows - 1 - row) * (cell + gap)
            context.fill(CGRect(x: x, y: y, width: cell, height: cell))
            let size = code.width * scale
            let inset = (cell - size) / 2
            context.draw(code, in: CGRect(x: x + inset, y: y + inset, width: size, height: size))
        }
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
