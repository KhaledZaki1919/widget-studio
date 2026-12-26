import SwiftUI
import WidgetKitCore

/// ADR-036 (Settings → Backup and sharing): back up every design to one file, bring designs in
/// from a backup, a design file or a QR code in a photo, and the bin (deleted designs, 30 days).
struct BackupView: View {
    @Environment(DesignsModel.self) private var designs
    @State private var backupURL: URL?
    @Environment(AppState.self) private var appState
    @Environment(ProStore.self) private var pro
    @State private var request: BulkRequest?
    @State private var upgrade: UpgradeRequest?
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
                Button { DocumentPicker.present { request = BulkRequest(urls: $0) } } label: { Label("share.backup.import", systemImage: "square.and.arrow.down") }
                    .accessibilityIdentifier("ax.share.backup.import")
                Button { appState.isImportingQR = true } label: { Label("qr.import", systemImage: "qrcode.viewfinder") }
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
        .navigationDestination(item: $request) { ImportView(request: $0) }
        .paywall($upgrade)
        .onChange(of: designs.designs.map(\.id)) { _, _ in refresh() }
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
        backupURL = try? designs.backupFile(name: "WidgetStudio-\(formatter.string(from: .now))")
    }

    private func restore(_ entry: SharedStore.BinEntry) {
        Task {
            await pro.ready()
            do { try designs.restoreFromBin(entry.id) } catch {
                if let denied = UpgradeRequest(error, resume: { restore(entry) }) { upgrade = denied } else { message = "share.import.failed" }
            }
            refresh()
        }
    }

    private func remove(_ id: String?) {
        try? designs.store.removeFromBin(id: id)
        refresh()
    }
}
