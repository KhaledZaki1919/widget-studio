import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import Vision
import WidgetKitCore

/// ADR-036 (Settings → Backup and sharing): back up every design to one file, bring designs in
/// from a backup, a design file or a QR code in a photo, and the bin (deleted designs, 30 days).
struct BackupView: View {
    @Environment(DesignsModel.self) private var designs
    @State private var backupURL: URL?
    @State private var importing = false
    @State private var photoItem: PhotosPickerItem?
    @State private var message: LocalizedStringKey?
    @State private var bin: [SharedStore.BinEntry] = []
    @State private var confirmingEmpty = false

    var body: some View {
        List {
            Section {
                if let backupURL {
                    ShareLink(item: backupURL) { Label("share.backup.export", systemImage: "square.and.arrow.up") }
                        .accessibilityIdentifier("ax.share.backup.export")
                } else {
                    Text("share.backup.empty").foregroundStyle(.secondary)
                }
                Button { importing = true } label: { Label("share.backup.import", systemImage: "square.and.arrow.down") }
                    .accessibilityIdentifier("ax.share.backup.import")
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label("share.qr.scan", systemImage: "qrcode.viewfinder")
                }
                .accessibilityIdentifier("ax.share.qr.scan")
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("share.backup.section")
            } footer: {
                Text("share.backup.footer")
            }
            Section {
                if bin.isEmpty {
                    Text("bin.empty").foregroundStyle(.secondary)
                }
                ForEach(bin) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: entry.design.name)
                            Text(entry.deleted, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("bin.restore") { restore(entry) }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("ax.bin.restore")
                    }
                    .swipeActions {
                        Button(role: .destructive) { remove(entry.id) } label: { Label("bin.delete", systemImage: "trash") }
                    }
                }
                if !bin.isEmpty {
                    Button("bin.emptyAll", role: .destructive) { confirmingEmpty = true }
                        .accessibilityIdentifier("ax.bin.emptyAll")
                }
            } header: {
                Text("bin.title")
            } footer: {
                Text("bin.footer")
            }
        }
        .navigationTitle("share.backup.title")
        .onAppear(perform: refresh)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .json], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) { importData(data) } else { message = "share.import.failed" }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            Task { await scan(item) }
        }
        .confirmationDialog("bin.emptyAll.title", isPresented: $confirmingEmpty, titleVisibility: .visible) {
            Button("bin.emptyAll", role: .destructive) { remove(nil) }
        }
    }

    private func refresh() {
        bin = designs.store.bin()
        let all = designs.store.designs()
        guard !all.isEmpty else {
            backupURL = nil
            return
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        backupURL = try? designs.shareFile(all, name: "WidgetStudio-\(formatter.string(from: .now))")
    }

    private func importData(_ data: Data) {
        do {
            let restored = try DesignSharing.restore(data)
            show(designs.restore(restored.designs.map { (design: $0.0, image: $0.1) }), skipped: restored.skipped)
        } catch DesignSharing.ImportError.newerVersion {
            message = "share.import.newer"
        } catch {
            message = "share.import.failed"
        }
        refresh()
    }

    private func show(_ result: DesignsModel.Restored, skipped: Int) {
        let left = skipped + result.failed.count
        message = if left > 0 {
            "share.import.partial \(result.added.count) \(left)"
        } else if result.duplicates > 0 {
            "share.import.duplicates \(result.added.count) \(result.duplicates)"
        } else {
            "share.import.done \(result.added.count)"
        }
    }

    private func scan(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data)?.cgImage else {
            message = "share.qr.none"
            return
        }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let texts = (request.results ?? []).compactMap(\.payloadStringValue)
        guard let text = texts.first(where: { $0.hasPrefix(DesignSharing.qrPrefix) }) else {
            message = "share.qr.none"
            return
        }
        do {
            let (design, image) = try DesignSharing.decodeQR(text)
            show(designs.restore([(design: design, image: image)]), skipped: 0)
        } catch {
            message = "share.import.failed"
        }
        refresh()
    }

    private func restore(_ entry: SharedStore.BinEntry) {
        try? designs.store.restoreFromBin(id: entry.id)
        designs.reloadAndNotify()
        refresh()
    }

    private func remove(_ id: String?) {
        try? designs.store.removeFromBin(id: id)
        refresh()
    }
}
