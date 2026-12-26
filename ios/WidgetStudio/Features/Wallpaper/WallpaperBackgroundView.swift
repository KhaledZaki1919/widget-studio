import PhotosUI
import SwiftUI
import UIKit
import WidgetKitCore

/// ADR-033: a "transparent" background. The user picks a screenshot of an empty home screen
/// page and where the widget sits; the matching part of the wallpaper becomes the design's
/// bottom photo layer, so the widget seems to show the wallpaper through it.
struct WallpaperBackgroundView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: EditorModel
    @State private var item: PhotosPickerItem?
    @State private var screenshot: CGImage?
    @State private var row: WallpaperCrop.Row = .top
    @State private var column: WallpaperCrop.Column = .left
    @State private var offsetX: Double = 0
    @State private var offsetY: Double = 0
    @State private var failed = false

    private var family: SpecFamily { model.design.spec.family }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("wallpaper.steps")
                        .font(.footnote)
                    PhotosPicker(selection: $item, matching: .screenshots) {
                        Label(screenshot == nil ? "wallpaper.pick" : "wallpaper.change", systemImage: "photo.on.rectangle")
                    }
                    .accessibilityIdentifier("ax.wallpaper.pick")
                }
                if screenshot != nil {
                    Section("wallpaper.position") {
                        Picker("wallpaper.row", selection: $row) {
                            ForEach(WallpaperCrop.rows(for: family), id: \.self) { row in
                                Text(LocalizedStringKey(key: "wallpaper.row.\(row.rawValue)")).tag(row)
                            }
                        }
                        .pickerStyle(.segmented)
                        if family == .small {
                            Picker("wallpaper.column", selection: $column) {
                                Text("wallpaper.column.left").tag(WallpaperCrop.Column.left)
                                Text("wallpaper.column.right").tag(WallpaperCrop.Column.right)
                            }
                            .pickerStyle(.segmented)
                        }
                        VStack(alignment: .leading) {
                            Text("wallpaper.adjust").font(.footnote).foregroundStyle(.secondary)
                            Slider(value: $offsetX, in: -80...80, step: 1) { Text("wallpaper.adjust.x") }
                            Slider(value: $offsetY, in: -80...80, step: 1) { Text("wallpaper.adjust.y") }
                        }
                    }
                    Section {
                        if let crop = cropped() {
                            DesignPreview(design: previewDesign, image: processed(crop), language: model.previewLanguage)
                                .frame(maxWidth: family.canvas.width)
                                .frame(maxWidth: .infinity)
                                .listRowBackground(Color.clear)
                        } else {
                            Text("wallpaper.unsupported").foregroundStyle(.secondary)
                        }
                    }
                }
                if model.hasWallpaperBackground {
                    Section {
                        Button("wallpaper.remove", role: .destructive) {
                            model.removeWallpaperBackground()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("wallpaper.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("common.cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("wallpaper.apply", action: apply)
                        .disabled(cropped() == nil)
                        .accessibilityIdentifier("ax.wallpaper.apply")
                }
            }
            .onChange(of: item) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        screenshot = EditorModel.upright(image, maxSide: 4096)
                    }
                }
            }
            .alert("wallpaper.failed", isPresented: $failed) { Button("common.ok", role: .cancel) {} }
        }
    }

    /// The design as it will look: with the background layer added (unless it shows a photo already).
    private var previewDesign: SavedDesign {
        WallpaperCrop.addingBackgroundLayer(to: model.design) ?? model.design
    }

    private func cropped() -> CGImage? {
        guard let screenshot else { return nil }
        let size = CGSize(width: screenshot.width, height: screenshot.height)
        guard var rect = WallpaperCrop.rect(screen: size, family: family, row: row, column: column) else { return nil }
        rect = WallpaperCrop.cardRect(rect, spec: model.design.spec).offsetBy(dx: offsetX, dy: offsetY)
        rect = rect.intersection(CGRect(origin: .zero, size: size))
        guard !rect.isNull, rect.width > 4, rect.height > 4 else { return nil }
        return screenshot.cropping(to: rect)
    }

    private func processed(_ crop: CGImage) -> CGImage? {
        let canvas = model.design.spec.canvas
        return ImageProcessing.prepare(crop, frame: Frame(x: 0, y: 0, w: canvas.width, h: canvas.height), layer: ImageLayer(source: "user_image", fit: .fill))
    }

    private func apply() {
        guard let crop = cropped(), let photo = processed(crop) else { return }
        guard model.useWallpaperBackground(photo) else {
            failed = true
            return
        }
        dismiss()
    }
}
