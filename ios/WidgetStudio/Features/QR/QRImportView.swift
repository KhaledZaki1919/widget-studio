import PhotosUI
import SwiftUI
import WidgetKitCore

/// Import Widget via QR (ADR-048): with the camera, from a picture on this phone, or from the file itself. A code only
/// ever becomes a preview; links and other codes are refused and never opened.
struct QRImportView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Step] = []
    @State private var photo: PhotosPickerItem?
    @State private var isReading = false
    @State private var problem: Problem?
    /// A code that names a file: the file still has to be picked.
    @State private var awaited: WidgetQR.FileReference?

    enum Step: Hashable {
        case camera
        case choose([SavedDesign])
        case review(BulkRequest)

        static func == (left: Step, right: Step) -> Bool { left.key == right.key }
        func hash(into hasher: inout Hasher) { hasher.combine(key) }
        private var key: String {
            switch self {
            case .camera: "camera"
            case .choose(let list): "choose " + list.map(\.id).joined()
            case .review(let request): request.id.uuidString
            }
        }
    }

    enum Problem: String {
        case none, foreign, damaged, newer, template, tooLarge, wrongFile, unreadable
        var text: LocalizedStringKey { LocalizedStringKey(key: "qr.problem.\(rawValue)") }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let awaited {
                    Section {
                        Label { Text("qr.file.needed \(awaited.name)") } icon: { Image(systemName: "doc.badge.ellipsis") }
                        Button("qr.file.pick") { pickFile() }.accessibilityIdentifier("ax.qr.pickMatching")
                    } footer: { Text("qr.file.footer") }
                }
                if let problem {
                    Section { Label(problem.text, systemImage: "exclamationmark.triangle").font(.subheadline).accessibilityIdentifier("ax.qr.problem") }
                }
                Section {
                    Button { start { path = [.camera] } } label: { option("qr.camera", "qr.camera.detail", "camera.viewfinder", .red) }
                        .accessibilityIdentifier("ax.qr.camera")
                    PhotosPicker(selection: $photo, matching: .images) { option("qr.photos", "qr.photos.detail", "photo.on.rectangle", .blue) }
                        .accessibilityIdentifier("ax.qr.photos")
                    Button { start(pickFile) } label: { option("qr.file", "qr.file.detail", "doc", .orange) }
                        .accessibilityIdentifier("ax.qr.file")
                } footer: { Text("qr.footer") }
                if isReading { HStack { Spacer(); ProgressView("qr.reading"); Spacer() } }
            }
            .navigationTitle("qr.import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("common.cancel") { dismiss() }.accessibilityIdentifier("ax.qr.cancel") }
            }
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .camera: QRScannerScreen { texts in receive(texts) }
                case .choose(let list): choice(list)
                case .review(let request): ImportView(request: request, close: { dismiss() })
                }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                photo = nil
                Task { await read(item) }
            }
        }
        #if DEBUG
        .task {
            // UI tests: the picture the Photos picker would return.
            if ProcessInfo.processInfo.arguments.contains("-uiTesting"), let file = ProcessInfo.processInfo.environment["WS_UITEST_QR"],
               let data = FileManager.default.contents(atPath: file) { await read(data) }
        }
        #endif
    }

    private func option(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ symbol: String, _ color: Color) -> some View {
        SettingsIcon(symbol: symbol, color: color) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(Color.primary)
                Text(detail).font(.caption).foregroundStyle(Color.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func start(_ action: () -> Void) {
        problem = nil
        action()
    }

    private func choice(_ list: [SavedDesign]) -> some View {
        List(list) { design in
            Button { path.append(.review(BulkRequest(scanned: design))) } label: {
                HStack(spacing: 12) {
                    DesignPreview(design: design, image: nil, language: RenderContext.preferredLanguage, sample: true).frame(width: 96, height: 72)
                    Text(verbatim: design.name).foregroundStyle(Color.primary)
                }
            }
            .accessibilityIdentifier("ax.qr.choice")
        }
        .navigationTitle("qr.choose")
    }

    // MARK: Reading

    private func read(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            problem = .unreadable
            return
        }
        await read(data)
    }

    private func read(_ data: Data) async {
        problem = nil
        isReading = true
        let texts = await Task.detached(priority: .userInitiated) { QRCodeImage.upright(data).map(QRCodeImage.read) }.value
        isReading = false
        guard let texts else {
            problem = .unreadable
            return
        }
        receive(texts)
    }

    private func receive(_ texts: [String]) {
        path = []
        problem = nil
        var found: [SavedDesign] = []
        var file: WidgetQR.FileReference?
        var failure: Problem = texts.isEmpty ? .none : .foreign
        for text in texts.prefix(8) where WidgetQR.isWidgetStudio(text) {
            do {
                switch try WidgetQR.read(text) {
                case .design(let design): found.append(design)
                case .file(let reference): file = reference
                }
            } catch DesignSharing.ImportError.newerVersion {
                failure = .newer
            } catch DesignSharing.ImportError.otherTemplate {
                failure = .template
            } catch DesignSharing.ImportError.tooLarge {
                failure = .tooLarge
            } catch {
                failure = .damaged
            }
        }
        if found.count > 1 { path = [.choose(found)] } else if let design = found.first {
            path = [.review(BulkRequest(scanned: design))]
        } else if let file { awaited = file } else { problem = failure }
    }

    private func pickFile() {
        DocumentPicker.present { urls in
            guard let url = urls.first else { return }
            problem = nil
            if let awaited {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                // The size first, so a wrong big file isn't read at all.
                guard (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == awaited.bytes, let data = try? Data(contentsOf: url), awaited.matches(data) else {
                    problem = .wrongFile
                    return
                }
                self.awaited = nil
            }
            path = [.review(BulkRequest(urls: urls))]
        }
    }
}
