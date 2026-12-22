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

    /// Saves (insert or update) a design, with a newly processed photo if there is one.
    func save(_ design: SavedDesign, newPhoto: CGImage?) throws {
        var design = design
        if let newPhoto {
            let lossless = (design.imageLayer?.layer.filter ?? .none) != .none
            design.imageFile = try store.storeImage(newPhoto, designID: design.id, lossless: lossless)
            if let file = design.imageFile { images[file] = newPhoto }
        }
        try store.save(design)
        store.removeUnusedImages()
        changed()
    }

    /// An imported design (ADR-036) with its already processed photo.
    func add(_ design: SavedDesign, imageData: Data?) {
        var design = design
        if let imageData, design.imageLayer != nil {
            let isPNG = imageData.starts(with: [0x89, 0x50, 0x4E, 0x47])
            design.imageFile = try? store.storeImageData(imageData, designID: design.id, fileExtension: isPNG ? "png" : "jpg")
        }
        try? store.save(design)
        changed()
    }

    /// After the bin gives a design back.
    func reloadAndNotify() {
        changed()
    }

    func rename(_ design: SavedDesign, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try? store.rename(id: design.id, to: String(trimmed.prefix(SavedDesign.maxNameLength)))
        changed()
    }

    func duplicate(_ design: SavedDesign, name: String) {
        _ = try? store.duplicate(id: design.id, name: String(name.prefix(SavedDesign.maxNameLength)))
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
            do { try store.restore(design, image: nil) } catch { deletionFailed = true }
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
    /// Create from image (M5), opened from the Library and My widgets.
    var isCreatingFromImage = false
    /// Files opened or shared to the app (Files, WhatsApp, Telegram…): bulk import in My widgets (ADR-027).
    var pendingBulk: BulkRequest?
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
