import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Drawing and reading QR codes (ADR-048): whole pixels per module, four clear modules around, nothing on top.
public enum QRCodeImage {
    public static let quietZone = 4

    /// One pixel per module, without a margin.
    public static func matrix(_ text: String) -> CGImage? {
        // Level M survives more damage; L keeps a long payload's modules large enough to scan.
        guard let medium = matrix(text, level: "M") else { return matrix(text, level: "L") }
        return medium.width > 121 ? matrix(text, level: "L") ?? medium : medium
    }

    /// The same at a fixed correction level. L gives the fewest modules, so the largest ones in the same space.
    public static func matrix(_ text: String, level: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = level
        guard let output = filter.outputImage, output.extent.width > 2 else { return nil }
        // Core Image adds a margin of one module.
        let code = output.extent.insetBy(dx: 1, dy: 1)
        return CIContext(options: [.useSoftwareRenderer: true]).createCGImage(output, from: code)
    }

    /// The code in its white area, at most `side` pixels wide.
    public static func image(_ text: String, side: Int, maxModule: Int = 14) -> CGImage? {
        guard let code = matrix(text) else { return nil }
        let modules = code.width + quietZone * 2
        let scale = min(side / modules, maxModule)
        guard scale >= 3 else { return nil }
        let size = modules * scale
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.interpolationQuality = .none
        context.draw(code, in: CGRect(x: quietZone * scale, y: quietZone * scale, width: code.width * scale, height: code.height * scale))
        return context.makeImage()
    }

    /// Every QR text in an upright picture, each once.
    public static func read(_ image: CGImage) -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        #if targetEnvironment(simulator)
        // The Simulator has no Neural Engine; the newer revisions fail there.
        request.revision = VNDetectBarcodesRequestRevision1
        #endif
        try? VNImageRequestHandler(cgImage: image).perform([request])
        var texts = (request.results ?? []).compactMap(\.payloadStringValue)
        if texts.isEmpty { texts = readCoreImage(image) }
        return texts.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private static func readCoreImage(_ image: CGImage) -> [String] {
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        return (detector?.features(in: CIImage(cgImage: image)) ?? []).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }

    /// Look closer if the first pass finds no QR codes, or only part of a multipart design.
    public static func readAll(_ image: CGImage) -> [String] {
        var texts = read(image)
        func needsRecovery() -> Bool { texts.isEmpty || WidgetQR.joined(texts).missing != nil }
        func append(_ recovered: [String]) {
            for text in recovered where !texts.contains(text) { texts.append(text) }
        }

        // Vision and Core Image can recognize different parts in the same picture.
        if !texts.isEmpty && needsRecovery() { append(readCoreImage(image)) }
        guard needsRecovery() else { return texts }
        // Large share cards may have no codes recognized at full scale. Use overlapping tiles
        // even in that case; don't stop until a complete set has actually been recovered.
        guard min(image.width, image.height) >= 600 else { return texts }
        for share in [0.6, 0.45] {
            let (width, height) = (Double(image.width) * share, Double(image.height) * share)
            for row in 0..<3 {
                for column in 0..<3 {
                    let tile = CGRect(x: (Double(image.width) - width) / 2 * Double(column), y: (Double(image.height) - height) / 2 * Double(row),
                                      width: width, height: height).integral
                    guard let crop = image.cropping(to: tile) else { continue }
                    let recovered = read(crop)
                    append(recovered)
                    if !recovered.isEmpty && needsRecovery() { append(readCoreImage(crop)) }
                    if !needsRecovery() { return texts }
                }
            }
        }
        return texts
    }

    /// A picked photo, upright (as its EXIF says) and at most `maxSide` pixels.
    public static func upright(_ data: Data, maxSide: Int = 4_096) -> CGImage? {
        guard data.count <= 60_000_000, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxSide]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Whether every code can be read from the picture as made, and again after a chat app shrank and compressed it.
    public static func isReadable(_ codes: [String], in png: Data) -> Bool {
        guard let image = upright(png), Set(codes).isSubset(of: readAll(image)), let small = upright(png, maxSide: 1_600) else { return false }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(destination, small, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        guard CGImageDestinationFinalize(destination), let chat = upright(data as Data) else { return false }
        return Set(codes).isSubset(of: readAll(chat))
    }
}
