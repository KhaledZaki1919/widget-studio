import CoreGraphics
import Foundation
import Observation
import WidgetKit
import WidgetKitCore

/// The app's view of saved designs. Everything goes through `SharedStore` (ADR-015), so the same
/// code shares designs with the widget once an App Group exists.
@MainActor
@Observable
final class DesignsModel {
    private(set) var designs: [SavedDesign] = []
    /// What the last delete removed, while Undo can still bring it back.
    private(set) var undoable: Deleted?
    struct Deleted {
        let token = UUID()
        let designs: [SavedDesign]
    }
    var deletionFailed = false
    let store: SharedStore
    /// Decoded photos by file name, for previews.
    @ObservationIgnored private var images: [String: CGImage] = [:]

    init(store: SharedStore = SharedStore()) {
        self.store = store
        reload()
    }

    var isShared: Bool { store.isShared }

    func reload() {
        designs = store.designs()
    }

    func image(for design: SavedDesign) -> CGImage? {
        guard let file = design.imageFile else { return nil }
        if let cached = images[file] { return cached }
        let image = store.image(named: file)
        images[file] = image
        return image
    }

    /// The verified membership, asked again at every write (ADR-048).
    @ObservationIgnored var membership: @MainActor () -> Membership = { .unknown }

    /// What Free and Pro allow now, with the designs on disk rather than the ones on screen.
    var access: FeatureAccess { FeatureAccess(membership: membership(), activeDesigns: store.designs().count, terms: RemoteModel.shared.controls.terms) }

    private func require(_ decision: AccessDecision) throws {
        guard decision == .allow else { throw AccessDenied(decision) }
    }

    /// Runs a store change; a full list becomes an upgrade request.
    private func writing<Value>(_ change: () throws -> Value) throws -> Value {
        do { return try change() } catch SharedStore.LimitError.designLimit {
            throw AccessDenied(access.membership.isKnown ? .upgrade(.designLimit) : .loading)
        }
    }

    /// Whether `design` may be saved. Editing a saved design is always allowed, apart from new Pro styling.
    func saveDecision(_ design: SavedDesign, proTools: Set<ProTool> = []) -> AccessDecision {
        let access = access
        if store.design(id: design.id) == nil {
            // The template it was opened from in this app, or an unchanged Pro drawing.
            // A rewarded ad opens one template for a while (ADR-054): it can be saved, and what was saved stays.
            let isOpen = AdsModel.shared.openUntil(design.templateID) != nil
            let isPremium = !isOpen && ((RemoteModel.shared.controls.access(design.templateID) == .pro) || TemplateCatalog.isProtected(design))
            let decision = access.newDesigns(premium: isPremium)
            if decision != .allow { return decision }
        }
        return access.style(proTools)
    }

    /// Saves (insert or update) a design, with a newly processed photo if there is one. Throws `AccessDenied` and changes
    /// nothing when Free doesn't allow it.
    func save(_ design: SavedDesign, newPhoto: CGImage?, proTools: Set<ProTool> = []) throws {
        try require(saveDecision(design, proTools: proTools))
        var design = design
        if let newPhoto {
            let lossless = (design.imageLayer?.layer.filter ?? .none) != .none
            design.imageFile = try store.storeImage(newPhoto, designID: design.id, lossless: lossless)
            if let file = design.imageFile { images[file] = newPhoto }
        }
        defer { store.removeUnusedImages() }
        _ = try writing { try store.save(design, limit: access.designLimit) }
        changed()
    }

    /// Imported designs, all or none, after the user confirmed them. `isRecovery`: the user's own backup, never limited.
    @discardableResult
    func add(_ candidates: [ImportCandidate], isArchive: Bool = false, isRecovery: Bool = false) throws -> [SavedDesign] {
        guard !candidates.isEmpty else { return [] }
        // The user's own backup always comes back (ADR-053).
        guard isRecovery || RemoteModel.shared.controls.isOn(.widgetImport) else { throw FeaturePaused() }
        let access = access
        try require(importDecision(candidates, isArchive: isArchive, isRecovery: isRecovery))
        var names = Set(designs.map(\.name))
        let items = candidates.map { candidate -> (design: SavedDesign, image: Data?) in
            var design = candidate.design
            if !isRecovery {
                design.name = BulkImport.uniqueName(design.name, taken: names)
                names.insert(design.name)
            }
            return (design, candidate.image)
        }
        let added = try writing { try store.add(items, limit: isRecovery ? nil : access.designLimit) }
        changed()
        return added
    }

    func importDecision(_ candidates: [ImportCandidate], isArchive: Bool = false, isRecovery: Bool = false) -> AccessDecision {
        guard !isRecovery else { return .allow }
        let access = access
        let bulk = access.importing(count: candidates.count, isArchive: isArchive)
        if bulk != .allow { return bulk }
        return access.newDesigns(candidates.count, premium: candidates.contains(where: \.isProtected))
    }

    /// Puts the photo a file brought into a saved design that is missing it; the design's own edits stay.
    func completePhoto(of design: SavedDesign, with data: Data) throws {
        guard var current = store.design(id: design.id), current.imageLayer != nil, current.imageFile == nil else { return }
        current.imageFile = try store.storeImageData(data, designID: current.id, fileExtension: data.starts(with: [0x89, 0x50]) ? "png" : "jpg")
        try store.save(current)
        changed()
    }

    /// The saved photo's bytes.
    func imageData(for design: SavedDesign) -> Data? {
        design.imageFile.flatMap { store.imageData(named: $0) }
    }

    /// Every design as they are, for the user's own keeping. Free for everyone.
    func backupFile(name: String) throws -> URL {
        let url = try SharePackage.newFolder().appendingPathComponent(name + "." + DesignSharing.backupExtension)
        try DesignSharing.backup(store.designs(), library: store.libraryID) { self.imageData(for: $0) }.write(to: url, options: .atomic)
        return url
    }

    /// Several designs in one file for someone else (Pro), each cleaned like a single share.
    func bundleFile(_ list: [SavedDesign], includePhotos: Bool) throws -> URL {
        guard RemoteModel.shared.controls.isOn(.widgetExport) else { throw FeaturePaused() }
        try require(access.sharing(count: list.count))
        let options = ShareSanitizer.Options(includePhotos: includePhotos)
        var photos: [String: Data] = [:]
        let clean = list.map { design -> SavedDesign in
            if includePhotos, let data = imageData(for: design) { photos[design.id] = ImportCandidate.cleanPhoto(data) }
            return ShareSanitizer.sanitize(design, hasPhoto: design.imageFile != nil, options: options).design
        }
        let url = try SharePackage.newFolder().appendingPathComponent("WidgetStudio-\(list.count)." + DesignSharing.backupExtension)
        try DesignSharing.backup(clean) { photos[$0.id] }.write(to: url, options: .atomic)
        return url
    }

    func restoreFromBin(_ id: String) throws {
        try writing { try store.restoreFromBin(id: id, limit: access.designLimit) }
        changed()
    }

    func rename(_ design: SavedDesign, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try? store.rename(id: design.id, to: String(trimmed.prefix(SavedDesign.maxNameLength)))
        changed()
    }

    func duplicate(_ design: SavedDesign, name: String, linked: Bool = false) throws {
        let access = access
        try require(access.newDesigns(premium: TemplateCatalog.isProtected(design)))
        _ = try writing { try store.duplicate(id: design.id, name: String(name.prefix(SavedDesign.maxNameLength)), linked: linked, limit: access.designLimit) }
        changed()
    }

    func delete(_ design: SavedDesign) {
        delete([design])
    }

    /// Removes designs; `undoDelete` brings them back for a few seconds.
    func delete(_ list: [SavedDesign]) {
        guard !list.isEmpty else { return }
        do { try store.delete(ids: Set(list.map(\.id))) }
        catch {
            deletionFailed = true
            reload()
            return
        }
        for file in list.compactMap(\.imageFile) { images.removeValue(forKey: file) }
        let deleted = Deleted(designs: list)
        undoable = deleted
        changed()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if self?.undoable?.token == deleted.token { self?.undoable = nil }
        }
    }

    func undoDelete() {
        guard let undoable else { return }
        for design in undoable.designs {
            do { try store.restoreFromBin(id: design.id, limit: access.designLimit) } catch { deletionFailed = true }
        }
        self.undoable = nil
        changed()
    }

    /// UI tests start from an empty list (and an empty bin).
    func deleteAll() {
        for design in store.designs() { try? store.delete(id: design.id) }
        try? store.removeFromBin(id: nil)
        changed()
    }

    private func changed() {
        reload()
        // My widget reads the store; it only sees it with an App Group (store mode, ADR-014).
        AppReloads.all("designs changed")
    }
}

/// The dashboard switched the feature off (ADR-053). Nothing was written.
struct FeaturePaused: Error {}

/// Which tab is showing; Save in the editor switches to My widgets.
@MainActor
@Observable
final class AppState {
    enum Tab: Hashable { case library, myWidgets, create, tasks, settings }
    var tab: Tab = .library
    /// My widgets' filter: 0 all, 1 Home Screen, 2 Lock Screen.
    var myWidgetsPlace = 0
    /// Opens My widgets where `design` is listed: a Lock Screen design opens that section (ADR-042).
    func showMyWidgets(containing design: SavedDesign) {
        if design.spec.family.isLockScreen { myWidgetsPlace = 2 } else if myWidgetsPlace == 2 { myWidgetsPlace = 1 }
        tab = .myWidgets
    }
    var creationFamily: SpecFamily?
    /// "Import Widget via QR", opened from Create and My widgets (ADR-048).
    var isImportingQR = false
    /// Create from image (M5), opened from the Library and My widgets.
    var isCreatingFromImage = false
    /// Opens it on "From a description" (ADR-061).
    var createsFromWords = false
    /// Files opened or shared to the app (Files, WhatsApp, Telegram…): bulk import in My widgets (ADR-027).
    var pendingBulk: BulkRequest?
    /// An import that waits while the user makes room in My widgets (ADR-048).
    var waitingImport: BulkRequest?
    /// A widget's add button: the Tasks tab opens its editor.
    var isAddingTask = false
    /// The introduction (M6): shown on first launch, reopenable from Settings.
    var isShowingOnboarding = !UserDefaults.standard.bool(forKey: AppState.onboardingDoneKey)
        || !UserDefaults.standard.bool(forKey: AppState.permissionsSeenKey)
    /// Users who finished the M6 introduction see only the permissions page, once (M6.1).
    var onboardingPermissionsOnly = UserDefaults.standard.bool(forKey: AppState.onboardingDoneKey)

    static let onboardingDoneKey = "onboardingDone"
    static let permissionsSeenKey = "permissionsPageSeen"

    func showIntroduction() {
        onboardingPermissionsOnly = false
        isShowingOnboarding = true
    }

    func finishOnboarding() {
        UserDefaults.standard.set(true, forKey: Self.onboardingDoneKey)
        UserDefaults.standard.set(true, forKey: Self.permissionsSeenKey)
        isShowingOnboarding = false
    }
}
