import SwiftUI
import UIKit
import WidgetKitCore

/// Saved designs (brief §7.4): preview, rename, duplicate, edit again, delete. Without an App
/// Group the home screen can't show them yet (ADR-014), which the banner explains.
struct MyWidgetsView: View {
    @Environment(DesignsModel.self) private var designs
    @Environment(AppState.self) private var appState
    @State private var editing: SavedDesign?
    @State private var renaming: SavedDesign?
    @State private var newName = ""
    @State private var deleting: SavedDesign?
    @State private var sharing: SavedDesign?
    @Environment(ProStore.self) private var pro
    @State private var upgrade: UpgradeRequest?
    /// Several designs in one file (Pro): with or without their photos.
    @State private var askingPhotos = false
    @State private var showBackup = false
    /// Select mode: delete many at once (ADR-028).
    private var destination: Int { appState.myWidgetsPlace }
    @State private var filterFamily: SpecFamily?
    private var filtered: [SavedDesign] {
        designs.designs.filter { design in
            if let filterFamily { return design.spec.hasLayout(for: filterFamily) }
            return destination == 0 || design.spec.family.isLockScreen == (destination == 2)
        }
    }

    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var confirmingMany = false
    /// Files, a folder or pasted designs (ADR-027).
    @State private var bulk: BulkRequest?
    @State private var pausedFeature: RemoteFeature?
    private let language = RenderContext.preferredLanguage

    private func takePendingBulk() {
        guard let pending = appState.pendingBulk else { return }
        appState.pendingBulk = nil
        bulk = pending
    }

    private func importClipboard() {
        bulk = BulkRequest(text: UIPasteboard.general.string ?? "")
    }

    private var picked: [SavedDesign] { designs.designs.filter { selected.contains($0.id) } }

    /// One design is an ordinary share; several go in one file with Pro.
    private func shareSelection() {
        if picked.count == 1 {
            sharing = picked.first
            return
        }
        guard RemoteModel.shared.controls.isOn(.widgetExport) else {
            pausedFeature = .widgetExport
            return
        }
        Task {
            await pro.ready()
            switch designs.access.sharing(count: picked.count) {
            case .allow: if picked.contains(where: { $0.imageFile != nil || $0.logos != nil }) { askingPhotos = true } else { sendSelection(photos: false) }
            case .upgrade(let reason): upgrade = UpgradeRequest(reason, resume: shareSelection)
            default: break
            }
        }
    }

    private func sendSelection(photos: Bool) {
        do {
            let file = try designs.bundleFile(picked, includePhotos: photos)
            SystemShare.present([file]) { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        } catch { designs.deletionFailed = true }
    }

    private func duplicate(_ design: SavedDesign, linked: Bool = false) {
        Task {
            await pro.ready()
            do { try designs.duplicate(design, name: copyName(design), linked: linked) } catch {
                if let request = UpgradeRequest(error, resume: { duplicate(design, linked: linked) }) { upgrade = request } else { designs.deletionFailed = true }
            }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !designs.isShared {
                    Label("mywidgets.storeMode", systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(uiColor: .secondarySystemGroupedBackground)))
                        .accessibilityIdentifier("ax.mywidgets.storeMode")
                }
                if let waiting = appState.waitingImport {
                    HStack {
                        Text("import.waiting").font(.footnote)
                        Spacer()
                        Button("import.waiting.continue") {
                            appState.waitingImport = nil
                            selecting = false
                            bulk = waiting
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("ax.mywidgets.continueImport")
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(uiColor: .secondarySystemGroupedBackground)))
                }
                if !designs.designs.isEmpty {
                    Picker("create.size", selection: Binding(get: { appState.myWidgetsPlace }, set: { appState.myWidgetsPlace = $0 })) {
                        Text("library.all").tag(0)
                        Text(language.hasPrefix("ar") ? "الرئيسية" : "Home Screen").tag(1)
                        Text(language.hasPrefix("ar") ? "القفل" : "Lock Screen").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .disabled(selecting)
                    .accessibilityIdentifier("ax.mywidgets.place")
                    .onChange(of: destination) { _, _ in filterFamily = nil }
                    DestinationPicker(family: $filterFamily, destination: destination).disabled(selecting)
                }
                if designs.designs.isEmpty {
                    emptyState
                } else if filtered.isEmpty {
                    ContentUnavailableView.search
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14, alignment: .top), GridItem(.flexible(), spacing: 14, alignment: .top)],
                              spacing: 18) {
                        ForEach(filtered) { design in
                            card(design)
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .accessibilityIdentifier("ax.mywidgets.list")
        .navigationTitle("mywidgets.title")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { appState.isImportingQR = true } label: { Image(systemName: "qrcode.viewfinder") }
                    .accessibilityLabel(Text("qr.import"))
                    .accessibilityIdentifier("ax.mywidgets.qr")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        appState.isCreatingFromImage = true
                    } label: {
                        Label("create.button", systemImage: "wand.and.stars")
                    }
                    .accessibilityIdentifier("ax.mywidgets.create")
                    Button { appState.isImportingQR = true } label: { Label("qr.import", systemImage: "qrcode.viewfinder") }
                        .accessibilityIdentifier("ax.mywidgets.importQR")
                    Button {
                        DocumentPicker.present { bulk = BulkRequest(urls: $0) }
                    } label: {
                        Label("mywidgets.import", systemImage: "square.and.arrow.down")
                    }
                    .accessibilityIdentifier("ax.mywidgets.import")
                    Button {
                        DocumentPicker.present(folder: true) { bulk = BulkRequest(urls: $0) }
                    } label: {
                        Label("mywidgets.importFolder", systemImage: "folder")
                    }
                    .accessibilityIdentifier("ax.mywidgets.importFolder")
                    Button {
                        importClipboard()
                    } label: {
                        Label("mywidgets.importClipboard", systemImage: "doc.on.clipboard")
                    }
                    .accessibilityIdentifier("ax.mywidgets.importClipboard")
                    Button {
                        showBackup = true
                    } label: {
                        Label("share.backup.title", systemImage: "externaldrive")
                    }
                    .accessibilityIdentifier("ax.mywidgets.backup")
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(Text("tab.create"))
                .accessibilityIdentifier("ax.mywidgets.add")
            }
            if !designs.designs.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button(selecting ? "common.done" : "mywidgets.select") {
                        selecting.toggle()
                        selected = []
                    }
                    .accessibilityIdentifier("ax.mywidgets.select")
                }
            }
        }
    }

    var body: some View {
        list
        .safeAreaInset(edge: .bottom) { bottomBar }
        .confirmationDialog("mywidgets.delete.many", isPresented: $confirmingMany, titleVisibility: .visible) {
            Button("mywidgets.delete.confirm", role: .destructive) {
                let targets = designs.designs.filter { selected.contains($0.id) }
                selected.removeAll()
                selecting = false
                designs.delete(targets)
            }
            .accessibilityIdentifier("ax.mywidgets.deleteMany.confirm")
        }
        .onChange(of: designs.designs.map(\.id)) { _, ids in
            selected.formIntersection(ids)
            if ids.isEmpty { selecting = false; filterFamily = nil }
        }
        .alert(language.hasPrefix("ar") ? "تعذّر حفظ التغييرات" : "Couldn’t save changes",
               isPresented: Binding(get: { designs.deletionFailed }, set: { designs.deletionFailed = $0 })) {
            Button("common.done", role: .cancel) {}
        }
        .onAppear {
            designs.reload()
            takePendingBulk()
        }
        .onChange(of: appState.pendingBulk) { _, _ in takePendingBulk() }
        .navigationDestination(item: $bulk) { ImportView(request: $0) }
        .paywall($upgrade)
        .pausedAlert($pausedFeature)
        .onChange(of: appState.waitingImport) { _, waiting in
            // Making room for an import: the list, ready to select.
            guard waiting != nil else { return }
            bulk = nil
            selecting = true
        }
        .confirmationDialog("share.many.photos", isPresented: $askingPhotos, titleVisibility: .visible) {
            Button("share.many.withPhotos") { sendSelection(photos: true) }
            Button("share.many.withoutPhotos") { sendSelection(photos: false) }
            Button("common.cancel", role: .cancel) {}
        }
        .navigationDestination(isPresented: $showBackup) { BackupView() }
        .sheet(item: $editing) { design in
            EditorView(design: design, isNew: false)
        }
        .sheet(item: $sharing) { design in
            FeatureGate(feature: .widgetExport) { ShareDesignView(design: design, photo: designs.imageData(for: design), language: language) }
        }
        .alert("mywidgets.rename.title", isPresented: renameBinding) {
            TextField("mywidgets.rename.placeholder", text: $newName)
                .accessibilityIdentifier("ax.mywidgets.rename.field")
            Button("common.cancel", role: .cancel) {}
            Button("common.save") {
                if let renaming { designs.rename(renaming, to: newName) }
            }
            .accessibilityIdentifier("ax.mywidgets.rename.save")
        }
        .confirmationDialog("mywidgets.delete.title", isPresented: deleteBinding, titleVisibility: .visible) {
            Button("mywidgets.delete.confirm", role: .destructive) {
                if let deleting { designs.delete(deleting) }
            }
            .accessibilityIdentifier("ax.mywidgets.delete.confirm")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            LogoMark(onDark: true)
                .frame(width: 84, height: 84)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(red: 0.055, green: 0.055, blue: 0.055)))
                .accessibilityHidden(true)
            Text("mywidgets.empty.title").font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            Text("mywidgets.empty.body").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button {
                    appState.tab = .library
                } label: {
                    Label("mywidgets.empty.browse", systemImage: "square.grid.2x2")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("ax.mywidgets.empty.browse")
                Button {
                    appState.isCreatingFromImage = true
                } label: {
                    Label("create.button", systemImage: "wand.and.stars")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("ax.mywidgets.empty.create")
            }
            .controlSize(.large)
            Button { appState.isImportingQR = true } label: { Label("qr.import", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier("ax.mywidgets.empty.qr")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ax.mywidgets.empty")
    }

    /// Delete for the selection, or Undo after a delete.
    @ViewBuilder private var bottomBar: some View {
        if selecting {
            HStack(spacing: 10) {
                Button(action: shareSelection) {
                    HStack(spacing: 6) {
                        Label("share.action", systemImage: "square.and.arrow.up")
                        if selected.count > 1, !pro.membership.isPro { ProBadge() }
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(selected.isEmpty)
                .accessibilityIdentifier("ax.mywidgets.shareMany")
                Button(role: .destructive) {
                    confirmingMany = true
                } label: {
                    Label("mywidgets.delete", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .disabled(selected.isEmpty)
                .accessibilityIdentifier("ax.mywidgets.deleteMany")
            }
            .buttonStyle(.bordered)
            .padding(12)
            .background(.bar)
        } else if designs.undoable != nil {
            HStack {
                Text("mywidgets.deleted").font(.footnote)
                Spacer()
                Button("mywidgets.undo") { designs.undoDelete() }
                    .accessibilityIdentifier("ax.mywidgets.undo")
            }
            .padding(12)
            .background(.bar)
        }
    }

    private func toggleSelection(_ design: SavedDesign) {
        if selected.contains(design.id) { selected.remove(design.id) } else { selected.insert(design.id) }
    }
}

// MARK: Cards and their actions

extension MyWidgetsView {
    private func card(_ design: SavedDesign) -> some View {
        Button {
            if selecting { toggleSelection(design) } else { editing = design }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                DesignPreview(design: design, image: designs.image(for: design), language: language)
                    .overlay(alignment: .topTrailing) {
                        if selecting {
                            Image(systemName: selected.contains(design.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .symbolRenderingMode(.multicolor)
                                .foregroundStyle(selected.contains(design.id) ? Color.accentColor : .white)
                                .shadow(radius: 2)
                                .padding(6)
                                .accessibilityHidden(true)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: design.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(verbatim: subtitle(design))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: design.name))
        .accessibilityValue(Text(verbatim: subtitle(design)))
        .accessibilityHint(Text("mywidgets.row.hint"))
        .accessibilityAddTraits(selecting && selected.contains(design.id) ? .isSelected : [])
        .accessibilityIdentifier("ax.mywidgets.design")
        .contextMenu {
            Button { editing = design } label: { Label("mywidgets.edit", systemImage: "slider.horizontal.3") }
            Button { startRename(design) } label: { Label("mywidgets.rename", systemImage: "pencil") }
            Button { duplicate(design) } label: {
                Label("mywidgets.duplicate", systemImage: "plus.square.on.square")
            }
            if design.spec.state?.isEmpty == false {
                Button { duplicate(design, linked: true) } label: {
                    Label(language.hasPrefix("ar") ? "نسخة مرتبطة بنفس السجل" : "Duplicate with shared history", systemImage: "link")
                }
            }
            if design.spec.family.isLockScreen {
                Button { move(design, to: nil) } label: { Label("mywidgets.toHome", systemImage: "apps.iphone") }
            } else {
                Menu {
                    Button("editor.place.circular") { move(design, to: .circular) }
                    Button("editor.place.rectangular") { move(design, to: .rectangular) }
                    Button("editor.place.inline") { move(design, to: .inline) }
                } label: {
                    Label("mywidgets.toLock", systemImage: "lock.iphone")
                }
            }
            Button { sharing = design } label: { Label("share.widget", systemImage: "square.and.arrow.up") }
                .accessibilityIdentifier("ax.mywidgets.share")
            Button(role: .destructive) { deleting = design } label: { Label("mywidgets.delete", systemImage: "trash") }
        }
    }

    /// To the Lock Screen section or back (ADR-042); the list follows it.
    private func move(_ design: SavedDesign, to family: SpecFamily?) {
        let moved = design.moved(to: family)
        do { try designs.save(moved, newPhoto: nil) } catch {
            designs.deletionFailed = true
            return
        }
        filterFamily = nil
        appState.showMyWidgets(containing: moved)
    }

    /// "Weather · Medium".
    private func subtitle(_ design: SavedDesign) -> String {
        let size = switch design.spec.family {
        case .small: language == "ar" ? "صغير" : "Small"
        case .medium: language == "ar" ? "متوسط" : "Medium"
        case .large: language == "ar" ? "كبير" : "Large"
        case .xlarge: language == "ar" ? "كبير جدًا" : "Extra large"
        case .circular: language == "ar" ? "دائري للقفل" : "Lock circular"
        case .rectangular: language == "ar" ? "مستطيل للقفل" : "Lock rectangular"
        case .inline: language == "ar" ? "سطر للقفل" : "Lock inline"
        }
        let extra = design.spec.layoutFamilies.count > 1 ? design.spec.layoutFamilies.map(SizeBadges.letter).joined(separator: " ") : nil
        return [design.spec.category?.title.resolved(language: language), extra ?? size].compactMap { $0 }.joined(separator: " · ")
    }

    private func copyName(_ design: SavedDesign) -> String {
        language == "ar" ? "\(design.name) (نسخة)" : "\(design.name) (copy)"
    }

    private func startRename(_ design: SavedDesign) {
        newName = design.name
        renaming = design
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }
}
