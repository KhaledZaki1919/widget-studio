import Photos
import SwiftUI
import WidgetKitCore

/// Share Widget (ADR-036, ADR-048): one tap sends the design file and one picture with its preview and a working QR
/// code. Both come from the same cleaned copy, which the sender can review here first. Works on unsaved edits too:
/// nothing is saved and no place is used.
struct ShareDesignView: View {
    @Environment(\.dismiss) private var dismiss
    let design: SavedDesign
    /// The photo as stored, or the one just picked in the editor.
    let photo: Data?
    let language: String

    @State private var package: SharePackage?
    @State private var options = ShareSanitizer.Options()
    @State private var failed = false
    @State private var saved: Bool?

    var body: some View {
        NavigationStack {
            List {
                Section { preview.listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
                actions
                review
            }
            .navigationTitle("share.widget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.done") { dismiss() }.accessibilityIdentifier("ax.share.done")
                }
            }
            .task(id: "\(options)") { await prepare() }
            .onDisappear { package?.remove() }
        }
    }

    private func prepare() async {
        package?.remove()
        package = nil
        failed = false
        saved = nil
        do {
            let made = try await SharePackage.make(design, photo: photo, options: options, language: language)
            if Task.isCancelled { made.remove() } else { package = made }
        } catch {
            failed = true
        }
    }

    @ViewBuilder private var preview: some View {
        if let package {
            if let card = package.card.flatMap({ UIImage(contentsOfFile: $0.path) }) {
                Image(uiImage: card)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .frame(maxHeight: 420)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(Text("share.card.label \(package.design.name)"))
                    .accessibilityIdentifier("ax.share.card")
            } else if let picture = package.picture.flatMap({ UIImage(contentsOfFile: $0.path) }) {
                Image(uiImage: picture).resizable().scaledToFit().frame(maxHeight: 200).frame(maxWidth: .infinity)
            }
        } else if failed {
            ContentUnavailableView("share.failed", systemImage: "exclamationmark.triangle")
        } else {
            ProgressView("share.preparing").frame(maxWidth: .infinity, minHeight: 240)
        }
    }

    @ViewBuilder private var actions: some View {
        if let package {
            Section {
                if let card = package.card {
                    Button { SystemShare.present([package.file, card]) } label: {
                        Label("share.both", systemImage: "square.and.arrow.up").font(.headline).foregroundStyle(.white).labelStyle(FilledLabelStyle()).frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .accessibilityIdentifier("ax.share.both")
                } else {
                    Label("share.qr.unavailable", systemImage: "info.circle").font(.footnote)
                }
            } footer: {
                Text("share.both.footer")
            }
            Section {
                row("share.fileOnly", "doc", "file") { SystemShare.present([package.file]) }
                if let card = package.card {
                    row("share.qrOnly", "qrcode", "qr") { SystemShare.present([card]) }
                    row(saved == true ? "share.saveQR.done" : "share.saveQR", saved == true ? "checkmark.circle.fill" : "photo.badge.arrow.down", "saveQR") { save(card) }
                }
                if let picture = package.picture { row("share.picture", "photo", "picture") { SystemShare.present([picture]) } }
                row("share.toFiles", "folder", "toFiles") { SystemShare.saveToFiles([package.file] + [package.card].compactMap { $0 }) }
                if saved == false { Text("share.saveQR.failed").font(.footnote).foregroundStyle(.orange) }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    switch package.mode {
                    case .design, .parts: Text("share.mode.design")
                    case .template: Text("share.mode.template")
                    case .file: Text("share.mode.file")
                    case nil: EmptyView()
                    }
                    if package.missesPhoto { Text("share.missingPhoto") } else if package.review.hasPhoto, package.mode != .file { Text("share.photoInFileOnly") }
                }
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ symbol: String, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol) }.accessibilityIdentifier("ax.share.\(id)")
    }

    /// What the recipient gets and what stays here.
    @ViewBuilder private var review: some View {
        if let review = package?.review {
            Section {
                if review.hasPictures {
                    Toggle("share.include.photo", isOn: $options.includePhotos).accessibilityIdentifier("ax.share.includePhoto")
                }
                if !review.contacts.isEmpty {
                    Toggle("share.include.contacts", isOn: $options.keepContacts)
                    Text(verbatim: review.contacts.joined(separator: "\n")).font(.footnote).foregroundStyle(.secondary)
                }
                if !review.cleared.isEmpty {
                    note("share.review.cleared", review.cleared.map { $0.resolved(language: language) }.joined(separator: "، "))
                }
                if review.removedSecrets > 0 { Text("share.review.secrets \(review.removedSecrets)").font(.subheadline) }
                if !review.texts.isEmpty { note("share.review.texts", review.texts.joined(separator: "\n")) }
                Label("share.review.sample", systemImage: "eye.slash").font(.footnote).foregroundStyle(.secondary)
            } header: {
                Text("share.review")
            }
        }
    }

    private func note(_ title: LocalizedStringKey, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline)
            Text(verbatim: text).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func save(_ card: URL) {
        Task {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                saved = false
                return
            }
            saved = (try? await PHPhotoLibrary.shared().performChanges { PHAssetCreationRequest.creationRequestForAssetFromImage(atFileURL: card) }) != nil
        }
    }

    /// A file name without characters Files or chat apps reject.
    static func fileName(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters)).joined()
            .trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        return cleaned.isEmpty ? "widget" : String(cleaned.prefix(40))
    }
}

/// Inside a list a label's icon takes the tint, which disappears on a filled button of the same color.
private struct FilledLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) { configuration.icon.foregroundStyle(.white); configuration.title }
    }
}
