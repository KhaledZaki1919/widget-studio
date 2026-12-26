import ObjectiveC
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WidgetKitCore

/// The system file picker (ADR-027). It replaces SwiftUI's `fileImporter`: every file can be tapped
/// (`.item`, so a `.json` tagged as text or data is never greyed out, and `.zip` works), the picker
/// is presented over the top view controller so no `.sheet` on the same view can cancel it, and
/// files arrive as local copies, so reading needs no security scope.
@MainActor
enum DocumentPicker {
    private final class Delegate: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void

        init(onPick: @escaping ([URL]) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }
    }

    private static var key: UInt8 = 0

    static func present(folder: Bool = false, onPick: @escaping ([URL]) -> Void) {
        // UI tests only (`-uiTesting`): the files the picker would return.
        let testing = ProcessInfo.processInfo.arguments.contains("-uiTesting")
        if testing, let paths = ProcessInfo.processInfo.environment["WS_UITEST_IMPORT"] {
            onPick(paths.split(separator: ",").map { URL(fileURLWithPath: String($0)) })
            return
        }
        let picker = folder
            ? UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
            : UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = !folder
        // The import bug's control (ADR-027): this picker in single selection, as fileImporter was.
        if testing, ProcessInfo.processInfo.environment["WS_UITEST_SINGLE_PICK"] != nil { picker.allowsMultipleSelection = false }
        let delegate = Delegate(onPick: onPick)
        picker.delegate = delegate
        objc_setAssociatedObject(picker, &key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        topController()?.present(picker, animated: true)
    }

    static func topController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
