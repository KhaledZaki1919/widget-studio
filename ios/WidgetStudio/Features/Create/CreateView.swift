import SwiftUI
import UIKit
import WidgetKitCore

/// The Create tab (2026-12 redesign): every way to make a widget in one place: from a photo with
/// AI (or another AI), from a template, or from files, a folder, the clipboard or a backup.
struct CreateView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        List {
            Section {
                DestinationPicker(family: Binding(get: { appState.creationFamily }, set: { appState.creationFamily = $0 }))
            }
            Section {
                Button {
                    appState.isCreatingFromImage = true
                } label: {
                    HStack(spacing: 16) {
                        Image(systemName: "wand.and.stars")
                            .font(.title.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 64, height: 64)
                            .background(
                                LinearGradient(colors: [Color(red: 0.89, green: 0.14, blue: 0.10), Color(red: 0.55, green: 0.10, blue: 0.35)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                            )
                        VStack(alignment: .leading, spacing: 4) {
                            Text("create.hub.ai.title").font(.headline)
                            Text("create.hub.ai.subtitle").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("ax.create.hub.ai")
                row("create.hub.words", subtitle: "create.hub.words.subtitle", symbol: "text.bubble.fill", color: .indigo, id: "words") {
                    appState.createsFromWords = true
                    appState.isCreatingFromImage = true
                }
            } footer: {
                Text("create.hub.ai.footer")
            }

            Section {
                Button { appState.isImportingQR = true } label: {
                    HStack(spacing: 16) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.title.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 64, height: 64)
                            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ProTheme.black))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("qr.import").font(.headline)
                            Text("qr.import.subtitle").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("ax.create.hub.qr")
            }

            Section("create.hub.start") {
                row("create.hub.template", subtitle: "create.hub.template.subtitle", symbol: "square.grid.2x2", color: .blue, id: "template") {
                    appState.tab = .library
                }
            }

            Section {
                row("mywidgets.import", subtitle: "create.hub.files.subtitle", symbol: "doc", color: .orange, id: "files") {
                    DocumentPicker.present { open(BulkRequest(urls: $0)) }
                }
                row("mywidgets.importFolder", subtitle: nil, symbol: "folder", color: .teal, id: "folder") {
                    DocumentPicker.present(folder: true) { open(BulkRequest(urls: $0)) }
                }
                row("mywidgets.importClipboard", subtitle: "create.hub.clipboard.subtitle", symbol: "doc.on.clipboard", color: .purple, id: "clipboard") {
                    open(BulkRequest(text: UIPasteboard.general.string ?? ""))
                }
                NavigationLink {
                    BackupView()
                } label: {
                    SettingsIcon(symbol: "externaldrive.fill", color: .green) {
                        Text("create.hub.backup")
                    }
                }
                .accessibilityIdentifier("ax.create.hub.backup")
            } header: {
                Text("create.hub.import")
            } footer: {
                Text("bulk.pick.hint")
            }
        }
        .navigationTitle("create.hub.title")
    }

    /// Imports open in My widgets, where the result is listed.
    private func open(_ request: BulkRequest) {
        appState.pendingBulk = request
        appState.tab = .myWidgets
    }

    private func row(_ title: LocalizedStringKey, subtitle: LocalizedStringKey?, symbol: String, color: Color, id: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SettingsIcon(symbol: symbol, color: color) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    if let subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .accessibilityIdentifier("ax.create.hub.\(id)")
    }
}

/// A row label with a white symbol on a colored rounded square, like iOS Settings.
struct SettingsIcon<Title: View>: View {
    let symbol: String
    let color: Color
    @ViewBuilder let title: () -> Title

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(color.gradient))
                .accessibilityHidden(true)
            title()
        }
    }
}

struct DestinationPicker: View {
    @Binding var family: SpecFamily?
    var destination = 0
    private let arabic = RenderContext.preferredLanguage.hasPrefix("ar")

    var body: some View {
        Picker("create.size", selection: $family) {
            Text("library.all").tag(nil as SpecFamily?)
            Section(arabic ? "الشاشة الرئيسية" : "Home Screen") {
                ForEach(destination == 2 ? [] : SpecFamily.homeScreen, id: \.self) { size in
                    Text(TemplateDetailView.sizeName(size)).tag(Optional(size))
                }
            }
            Section(arabic ? "شاشة القفل" : "Lock Screen") {
                ForEach(destination == 1 ? [] : SpecFamily.lockScreen, id: \.self) { size in
                    Text(TemplateDetailView.sizeName(size)).tag(Optional(size))
                }
            }
        }
        .pickerStyle(.menu)
    }
}
