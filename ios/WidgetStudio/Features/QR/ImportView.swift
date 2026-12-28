import SwiftUI
import WidgetKitCore

/// What to import: picked or shared files, pasted text, or a design read from a QR code.
struct BulkRequest: Identifiable, Hashable {
    let id = UUID()
    var urls: [URL] = []
    var text: String?
    var scanned: SavedDesign?
    /// The photo that came inside the scanned picture.
    var scannedImage: Data?

    /// Only backups made by this app: they are read even while importing is switched off (ADR-053).
    var isBackup: Bool { !urls.isEmpty && text == nil && scanned == nil && urls.allSatisfy { $0.pathExtension.lowercased() == DesignSharing.backupExtension } }

    static func == (left: BulkRequest, right: BulkRequest) -> Bool { left.id == right.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// What one import holds, checked and not yet saved.
struct ImportReview: Sendable {
    var candidates: [ImportCandidate] = []
    var failed: [BulkImport.Failure] = []
    var duplicates = 0
    var skipped: [String] = []
    var isArchive = false
    var isRecovery = false
    var libraries: [String?] = []

    var fixedCount: Int { candidates.filter(\.fixed).count }

    /// Reads and checks everything off the main thread. The same checks for every way in (ADR-048).
    static func make(_ request: BulkRequest, retrying names: Set<String>?, saved: [SavedDesign], store: SharedStore, language: String,
                     progress: @escaping @Sendable (Int, Int) -> Void) -> ImportReview {
        var loaded = BulkImport.load(urls: request.urls)
        if let text = request.text { loaded.sources += BulkImport.sources(text: text, name: "1") }
        if let names { loaded.sources.removeAll { !names.contains($0.name) } }
        var review = ImportReview(failed: loaded.failed, isArchive: loaded.hasArchive, libraries: loaded.libraries)
        review.isRecovery = loaded.isBackup && loaded.libraries.allSatisfy { library in
            store.isRecovery(library: library, designs: loaded.shared.filter { $0.origin == .backup(library: library) }.map(\.design))
        }
        var found = loaded.shared.map { ImportCandidate(design: $0.design, image: $0.image, keepsTargets: review.isRecovery) }
        if let scanned = request.scanned { found.append(ImportCandidate(design: scanned, image: request.scannedImage)) }
        let total = loaded.sources.count
        progress(0, total)
        let summary = BulkImport.run(loaded.sources, existing: [], language: language) { progress($0, total) }
        found += summary.added.map { ImportCandidate(design: $0.design, image: nil, fixed: $0.fixed, needsEditing: $0.needsEditing) }
        review.failed += summary.failed
        review.skipped = summary.skipped
        review.duplicates = summary.duplicates.count
        if review.isRecovery {
            // One's own designs are the same only when everything is, names and photos included.
            var known = Set(saved.map { DesignSharing.identity($0, image: $0.imageFile.flatMap { store.imageData(named: $0) }) })
            review.candidates = found.filter { known.insert(DesignSharing.identity($0.design, image: $0.image)).inserted }
            review.duplicates += found.count - review.candidates.count
        } else if found.count == 1 {
            // A single design that is already here gets a question instead of a silent skip.
            review.candidates = found
        } else {
            let unique = ImportCandidate.unique(found, saved: saved) { $0.imageFile.flatMap { store.imageData(named: $0) } }
            review.candidates = unique.new
            review.duplicates += unique.duplicates
        }
        return review
    }
}

/// Import (ADR-027, ADR-048): look first, then one tap adds. Nothing is saved, opened or run before that tap.
struct ImportView: View {
    @Environment(DesignsModel.self) private var designs
    @Environment(LiveDataModel.self) private var live
    @Environment(ProStore.self) private var pro
    @Environment(AppState.self) private var appState
    let request: BulkRequest
    /// Leaves the whole import flow (the QR sheet).
    var close: (() -> Void)?

    @State private var done = 0
    @State private var total = 0
    @State private var review: ImportReview?
    @State private var working: Task<ImportReview, Never>?
    @State private var added: [SavedDesign] = []
    @State private var isFinished = false
    @State private var opened: SavedDesign?
    @State private var duplicate: SavedDesign?
    @State private var isFull = false
    @State private var isSaving = false
    @State private var saveFailed = false
    @State private var upgrade: UpgradeRequest?
    @State private var fixCopied = false
    /// Importing is switched off and this isn't the user's own backup.
    @State private var isPaused = false
    private let language = RenderContext.preferredLanguage

    var body: some View {
        Group {
            if isPaused {
                if case .paused(let message) = RemoteModel.shared.controls.status(.widgetImport) { FeaturePausedView(message: message) } else { FeaturePausedView(message: nil) }
            } else if let review {
                List {
                    if isFinished { finished(review) } else if let only = review.candidates.first, review.candidates.count == 1, !review.isRecovery {
                        single(only, review)
                    } else {
                        many(review)
                    }
                    problems(review)
                }
                .safeAreaInset(edge: .bottom) { if !isPaused, !isFinished, !review.candidates.isEmpty { importBar(review) } }
            } else {
                progress
            }
        }
        .navigationTitle(isFinished ? "bulk.title" : "import.preview.title")
        .navigationBarTitleDisplayMode(.inline)
        .task { if review == nil { await load() } }
        .sheet(item: $opened) { EditorView(design: $0, isNew: false, imported: ShareSanitizer.needsSetup($0)) }
        .paywall($upgrade)
        .confirmationDialog("import.duplicate.title", isPresented: Binding(get: { duplicate != nil }, set: { if !$0 { duplicate = nil } }), titleVisibility: .visible, presenting: duplicate) { saved in
            if let candidate = review?.candidates.first, candidate.completes(saved), let photo = candidate.image {
                Button("import.duplicate.photo") { complete(saved, photo) }.accessibilityIdentifier("ax.import.completePhoto")
            }
            Button("import.duplicate.open") { opened = designs.designs.first { $0.id == saved.id } }.accessibilityIdentifier("ax.import.openExisting")
            Button("import.duplicate.copy") { commit() }.accessibilityIdentifier("ax.import.saveCopy")
            Button("common.cancel", role: .cancel) {}
        } message: { Text("import.duplicate.body \($0.name)") }
        .confirmationDialog("import.full.title", isPresented: $isFull, titleVisibility: .visible) {
            Button("import.full.manage") { manage() }.accessibilityIdentifier("ax.import.manage")
            Button("pro.upgrade") { upgrade = UpgradeRequest(.designLimit, resume: commit) }.accessibilityIdentifier("ax.import.upgrade")
            Button("common.cancel", role: .cancel) {}
        } message: { Text("import.full.body \(designs.access.terms.freeDesigns)") }
        .alert("import.saveFailed", isPresented: $saveFailed) { Button("common.ok", role: .cancel) {} }
    }

    private var progress: some View {
        VStack(spacing: 12) {
            ProgressView(value: Double(done), total: Double(max(total, 1)))
            Text("bulk.progress \(done) \(total)").font(.footnote).foregroundStyle(.secondary)
            if let working {
                Button("create.batch.stop", role: .destructive) { working.cancel() }.buttonStyle(.bordered).accessibilityIdentifier("ax.bulk.stop")
            }
        }
        .padding(32)
        .accessibilityIdentifier("ax.bulk.progress")
    }

    private func load(retrying names: Set<String>? = nil) async {
        let isOn = RemoteModel.shared.controls.isOn(.widgetImport)
        guard isOn || request.isBackup else {
            isPaused = true
            return
        }
        let (request, saved, store, language) = (request, designs.designs, designs.store, language)
        review = nil
        let work = Task.detached(priority: .userInitiated) {
            ImportReview.make(request, retrying: names, saved: saved, store: store, language: language) { index, count in
                Task { @MainActor in (done, total) = (index, count) }
            }
        }
        working = work
        let made = await work.value
        working = nil
        isPaused = !isOn && !made.isRecovery
        review = made
    }

    // MARK: Before the tap

    @ViewBuilder private func single(_ item: ImportCandidate, _ review: ImportReview) -> some View {
        Section {
            VStack(spacing: 14) {
                preview(item).frame(maxHeight: 260).frame(maxWidth: .infinity)
                Text(verbatim: item.design.name).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                    .accessibilityIdentifier("ax.import.name")
                HStack(spacing: 6) {
                    ForEach(item.families, id: \.self) { family in
                        Text(TemplateDetailView.sizeName(family))
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color(uiColor: .tertiarySystemFill)))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        } footer: {
            Text("import.preview.sample")
        }
        Section {
            facts(item)
            Label("import.preview.safe", systemImage: "lock.shield").font(.subheadline)
        }
        if item.isProtected { proNote }
    }

    @ViewBuilder private func facts(_ item: ImportCandidate) -> some View {
        if item.missingPhoto { Label("import.missingPhoto", systemImage: "photo.badge.exclamationmark").font(.subheadline).foregroundStyle(.orange) }
        if !item.setup.isEmpty {
            Label { Text("import.setup \(item.setup.map { $0.resolved(language: language) }.joined(separator: "، "))") } icon: { Image(systemName: "slider.horizontal.3") }
                .font(.subheadline)
        }
        if item.needsEditing { Label("editor.layout.needsEditing", systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange) }
    }

    private var proNote: some View {
        Section {
            HStack(spacing: 10) {
                ProBadge()
                Text("import.proDesign").font(.subheadline)
            }
        }
    }

    @ViewBuilder private func many(_ review: ImportReview) -> some View {
        Section {
            Label("import.found \(review.candidates.count)", systemImage: "square.stack.3d.up").accessibilityIdentifier("ax.import.found")
            if review.isRecovery { Label("import.recovery", systemImage: "externaldrive.badge.checkmark").font(.subheadline) }
            if review.fixedCount > 0 { Label("bulk.fixed \(review.fixedCount)", systemImage: "wand.and.stars") }
            if review.duplicates > 0 { Label("bulk.duplicates \(review.duplicates)", systemImage: "equal.circle") }
            if !review.isRecovery, !pro.membership.isPro, !review.candidates.isEmpty {
                HStack(spacing: 10) {
                    ProBadge()
                    Text("pro.reason.bulkImport").font(.subheadline)
                }
            }
        }
        Section {
            ForEach(review.candidates) { item in
                HStack(spacing: 12) {
                    preview(item).frame(width: 84, height: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: item.design.name)
                        Text(TemplateDetailView.sizeName(item.design.spec.family)).font(.caption).foregroundStyle(.secondary)
                        if !review.isRecovery { facts(item).font(.caption) }
                    }
                }
            }
        }
    }

    private func preview(_ item: ImportCandidate) -> some View {
        DesignPreview(design: item.design, image: item.image.flatMap { QRCodeImage.upright($0, maxSide: 1_024) }, language: language, sample: true)
    }

    private func importBar(_ review: ImportReview) -> some View {
        Button { importTapped(review) } label: {
            HStack(spacing: 8) {
                if isSaving { ProgressView().tint(.white) }
                Text(review.candidates.count == 1 ? LocalizedStringKey("import.one") : review.isRecovery ? "import.restore \(review.candidates.count)" : "import.many \(review.candidates.count)")
                if !pro.membership.isPro, pro.membership.isKnown, needsPro(review) { ProBadge() }
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .disabled(isSaving)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .accessibilityIdentifier("ax.import.confirm")
    }

    private func needsPro(_ review: ImportReview) -> Bool {
        !review.isRecovery && (review.candidates.count > 1 || review.isArchive || review.candidates.contains(where: \.isProtected))
    }

    // MARK: The tap

    private func importTapped(_ review: ImportReview) {
        if !review.isRecovery, review.candidates.count == 1, let saved = review.candidates[0].duplicate(in: designs.designs) {
            duplicate = saved
            return
        }
        commit()
    }

    /// Checks again and saves in one step. After an upgrade it runs once more, by itself.
    private func commit() {
        guard let review, !isSaving, !isFinished else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            await pro.ready()
            do {
                added = try designs.add(review.candidates, isArchive: review.isArchive, isRecovery: review.isRecovery)
                if review.isRecovery { review.libraries.forEach(designs.store.adopt(library:)) }
                isFinished = true
                if added.count == 1, !review.isRecovery { opened = added.first }
                if review.isRecovery { await WidgetPermissions.request(for: added.map(\.spec), live: live) }
            } catch let denied as AccessDenied {
                if case .upgrade(.designLimit) = denied.decision { isFull = true } else { upgrade = UpgradeRequest(denied, resume: commit) }
            } catch {
                saveFailed = true
            }
        }
    }

    private func complete(_ saved: SavedDesign, _ photo: Data) {
        do {
            try designs.completePhoto(of: saved, with: photo)
            opened = designs.designs.first { $0.id == saved.id }
        } catch { saveFailed = true }
    }

    /// The import stays where it was; My widgets opens to make room.
    private func manage() {
        appState.waitingImport = request
        appState.isCreatingFromImage = false
        appState.tab = .myWidgets
        close?()
    }

    // MARK: After it

    @ViewBuilder private func finished(_ review: ImportReview) -> some View {
        Section {
            Label("bulk.added \(added.count)", systemImage: "checkmark.circle.fill").accessibilityIdentifier("ax.bulk.added")
            if review.fixedCount > 0 { Label("bulk.fixed \(review.fixedCount)", systemImage: "wand.and.stars") }
            if review.duplicates > 0 { Label("bulk.duplicates \(review.duplicates)", systemImage: "equal.circle") }
        }
        if !added.isEmpty {
            Section("bulk.addedList") {
                ForEach(added) { design in
                    HStack {
                        DesignPreview(design: design, image: designs.image(for: design), language: language).frame(width: 70, height: 60)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: design.name)
                            Text(TemplateDetailView.sizeName(design.spec.family)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("bulk.open") { opened = designs.designs.first { $0.id == design.id } }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("ax.bulk.open")
                    }
                }
            }
            PlacementGuide(families: Set(added.map(\.spec.family)))
        }
        if let close { Section { Button("common.done", action: close).accessibilityIdentifier("ax.import.done") } }
    }

    @ViewBuilder private func problems(_ review: ImportReview) -> some View {
        if review.candidates.isEmpty, review.failed.isEmpty, review.duplicates > 0 { Section { Text("import.allDuplicates") } }
        if !review.failed.isEmpty || !review.skipped.isEmpty {
            Section {
                if !review.failed.isEmpty {
                    Label("bulk.failed \(review.failed.count)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityIdentifier("ax.bulk.failed")
                }
                if !review.skipped.isEmpty { Label("bulk.skipped \(review.skipped.count)", systemImage: "pause.circle") }
                if !isFinished {
                    Button {
                        let names = Set(review.failed.map(\.name) + review.skipped)
                        // What can be imported stays; without anything to keep, only the failed ones are read again.
                        Task { await load(retrying: review.candidates.isEmpty ? names : nil) }
                    } label: { Label("bulk.retry", systemImage: "arrow.clockwise") }
                    .accessibilityIdentifier("ax.bulk.retry")
                }
            }
        }
        if !review.failed.isEmpty {
            Section("bulk.failedList") {
                ForEach(review.failed) { failure in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: failure.name).font(.subheadline)
                        Text(ExternalAIView.message(failure.error)).font(.caption).foregroundStyle(.secondary)
                        if case .invalid(let details) = failure.error {
                            Text(verbatim: details).font(.caption2.monospaced()).foregroundStyle(.secondary).environment(\.layoutDirection, .leftToRight)
                        }
                    }
                }
                Button {
                    UIPasteboard.general.string = BulkImport.fixRequest(review.failed)
                    fixCopied = true
                } label: {
                    Label(fixCopied ? LocalizedStringKey("create.external.fixCopied") : "create.external.copyFix",
                          systemImage: fixCopied ? "checkmark.circle.fill" : "arrow.uturn.left.circle")
                }
                .accessibilityIdentifier("ax.bulk.copyFix")
            }
        }
    }
}

/// How to put the design on the screen it was made for. iOS places widgets, the app can't.
struct PlacementGuide: View {
    let families: Set<SpecFamily>

    var body: some View {
        if families.contains(where: { !$0.isLockScreen }) {
            Section { Text("place.home.steps").font(.subheadline) } header: { Label("place.home.title", systemImage: "apps.iphone") }
        }
        if families.contains(where: \.isLockScreen) {
            Section { Text("place.lock.steps").font(.subheadline) } header: { Label("place.lock.title", systemImage: "lock.iphone") }
        }
    }
}
