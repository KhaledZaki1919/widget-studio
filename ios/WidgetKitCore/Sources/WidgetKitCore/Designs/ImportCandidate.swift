import Foundation
import ImageIO

/// A received design, checked and ready to look at (ADR-048). Camera, photo, file, JSON and .zip all become this,
/// and nothing is saved until the user taps Import.
public struct ImportCandidate: Sendable, Identifiable {
    public var id: String { design.id }
    public let design: SavedDesign
    public let image: Data?
    /// The layout was repaired or wired by the import checks.
    public var fixed = false
    public var needsEditing = false
    /// The design shows a photo that didn't come with it.
    public let missingPhoto: Bool
    /// Labels of the fields the recipient fills in.
    public let setup: [LocalizedText]
    /// An unchanged design of a Pro collection.
    public let isProtected: Bool
    public let fingerprint: String

    /// `keepsTargets`: the user's own backup keeps its links and Shortcuts; anything received loses them.
    public init(design: SavedDesign, image: Data?, keepsTargets: Bool = false, fixed: Bool = false, needsEditing: Bool = false) {
        let safe = keepsTargets ? design : ShareSanitizer.clearTargets(design).design
        let photo = image.flatMap(Self.cleanPhoto)
        self.design = safe
        self.image = safe.imageLayer == nil ? nil : photo
        self.fixed = fixed
        self.needsEditing = needsEditing
        missingPhoto = safe.imageLayer != nil && photo == nil
        setup = ShareSanitizer.needsSetup(safe).map(\.label)
        isProtected = TemplateCatalog.isProtected(safe)
        fingerprint = DesignSharing.fingerprint(safe)
    }

    /// Sizes and Lock Screen shapes with a layout of their own.
    public var families: [SpecFamily] {
        (design.spec.layoutFamilies + (design.parked ?? [:]).values.flatMap(\.layoutFamilies)).sorted { $0.rank < $1.rank }
    }

    /// A real image, no larger than the app's own photos (a widget has about 30 MB), without place, camera or time.
    public static func cleanPhoto(_ data: Data) -> Data? {
        guard data.count <= 12_000_000, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
              (1...12_000).contains(width), (1...12_000).contains(height) else { return nil }
        let limit = ImageProcessing.maxSide * 2
        let isTagged = info[kCGImagePropertyGPSDictionary] != nil || info[kCGImagePropertyTIFFDictionary] != nil
            || info[kCGImagePropertyIPTCDictionary] != nil || (info[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] != nil
        let isKnown = data.starts(with: [0x89, 0x50, 0x4E, 0x47]) || data.starts(with: [0xFF, 0xD8])
        if isKnown, !isTagged, max(width, height) <= limit { return data }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), limit)]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return SharedStore.encode(image, lossless: data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }

    /// Candidates of one import without repeats, and how many were already saved. Two designs that differ only in their
    /// photos are different.
    public static func unique(_ candidates: [ImportCandidate], saved: [SavedDesign], image: (SavedDesign) -> Data?) -> (new: [ImportCandidate], duplicates: Int) {
        var known: [String: [Data?]] = [:]
        for design in saved { known[DesignSharing.fingerprint(design), default: []].append(image(design)) }
        var new: [ImportCandidate] = []
        for candidate in candidates {
            let same = known[candidate.fingerprint, default: []]
            if same.contains(where: { candidate.image == nil || $0 == candidate.image }) { continue }
            known[candidate.fingerprint, default: []].append(candidate.image)
            new.append(candidate)
        }
        return (new, candidates.count - new.count)
    }

    /// The saved design this one is a copy of.
    public func duplicate(in saved: [SavedDesign]) -> SavedDesign? {
        saved.first { DesignSharing.fingerprint($0) == fingerprint }
    }

    /// Whether this copy brings the photo `saved` is missing.
    public func completes(_ saved: SavedDesign) -> Bool {
        image != nil && saved.imageLayer != nil && saved.imageFile == nil
    }
}
