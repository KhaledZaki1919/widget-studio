import AVFoundation
import SwiftUI
import UIKit
import WidgetKitCore

/// The in-app scanner (ADR-048). The camera is asked for only here, after "Scan with Camera"; it runs only while this
/// screen is in front, reads QR codes and records nothing.
struct QRScannerScreen: View {
    @Environment(\.scenePhase) private var scenePhase
    let onRead: ([String]) -> Void

    @State private var state: Access = .checking
    @State private var isForeign = false
    @State private var isInterrupted = false

    enum Access { case checking, ready, denied, restricted, missing }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch state {
            case .checking: ProgressView().tint(.white)
            case .ready:
                QRCamera(isRunning: scenePhase == .active, onRead: onRead, onForeign: { isForeign = true }, onInterruption: { isInterrupted = $0 })
                    .ignoresSafeArea()
                    .accessibilityLabel(Text("qr.camera.label"))
                RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.9), lineWidth: 3).frame(width: 270, height: 270).accessibilityHidden(true)
                VStack {
                    Spacer()
                    Text(isInterrupted ? "qr.camera.interrupted" : isForeign ? "qr.problem.foreign" : "qr.camera.hint")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.black.opacity(0.7)))
                        .padding(24)
                }
            case .denied: unavailable("qr.camera.denied", settings: true)
            case .restricted: unavailable("qr.camera.restricted", settings: false)
            case .missing: unavailable("qr.camera.missing", settings: false)
            }
        }
        .navigationTitle("qr.camera")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .task { await check(asking: true) }
        // Back from Settings with the camera allowed.
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await check(asking: false) } } }
    }

    private func check(asking: Bool) async {
        guard AVCaptureDevice.default(for: .video) != nil else {
            state = .missing
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: state = .ready
        case .notDetermined: if asking { state = await AVCaptureDevice.requestAccess(for: .video) ? .ready : .denied }
        case .restricted: state = .restricted
        default: state = .denied
        }
    }

    private func unavailable(_ text: LocalizedStringKey, settings: Bool) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill").font(.largeTitle).foregroundStyle(.white.opacity(0.7)).accessibilityHidden(true)
            Text(text).foregroundStyle(.white).multilineTextAlignment(.center).accessibilityIdentifier("ax.qr.camera.unavailable")
            if settings {
                Button("qr.camera.settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(32)
    }
}

private struct QRCamera: UIViewRepresentable {
    let isRunning: Bool
    let onRead: ([String]) -> Void
    let onForeign: () -> Void
    let onInterruption: (Bool) -> Void

    func makeCoordinator() -> QRCaptureSession { QRCaptureSession() }

    func makeUIView(context: Context) -> CameraPreview {
        let view = CameraPreview()
        view.backgroundColor = .black
        view.preview?.videoGravity = .resizeAspectFill
        view.preview?.session = context.coordinator.session
        update(context.coordinator)
        context.coordinator.configure()
        return view
    }

    func updateUIView(_ view: CameraPreview, context: Context) {
        update(context.coordinator)
        context.coordinator.set(running: isRunning)
    }

    private func update(_ session: QRCaptureSession) {
        (session.onRead, session.onForeign, session.onInterruption) = (onRead, onForeign, onInterruption)
    }

    static func dismantleUIView(_ view: CameraPreview, coordinator: QRCaptureSession) { coordinator.set(running: false) }

    final class CameraPreview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
    }
}

/// Owns the capture session on its own queue; stops at the first Widget Studio code.
final class QRCaptureSession: NSObject, AVCaptureMetadataOutputObjectsDelegate {
    let session = AVCaptureSession()
    var onRead: ([String]) -> Void = { _ in }
    var onForeign: () -> Void = {}
    var onInterruption: (Bool) -> Void = { _ in }
    private let queue = DispatchQueue(label: "com.khaled.widgetstudio.qr")
    private var isDone = false
    private var observers: [NSObjectProtocol] = []

    func configure() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] _ in self?.onInterruption(true) },
            center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main) { [weak self] _ in self?.onInterruption(false) },
        ]
        queue.async { [self] in
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera) else { return }
            session.beginConfiguration()
            // Dense codes need the detail.
            if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
            if session.canAddInput(input) { session.addInput(input) }
            let output = AVCaptureMetadataOutput()
            if session.canAddOutput(output) {
                session.addOutput(output)
                output.setMetadataObjectsDelegate(self, queue: .main)
                if output.availableMetadataObjectTypes.contains(.qr) { output.metadataObjectTypes = [.qr] }
            }
            session.commitConfiguration()
            if (try? camera.lockForConfiguration()) != nil {
                if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
                camera.unlockForConfiguration()
            }
        }
    }

    func set(running: Bool) {
        queue.async { [self] in
            if running, !session.isRunning { session.startRunning() } else if !running, session.isRunning { session.stopRunning() }
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !isDone else { return }
        let texts = objects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        let ours = texts.filter(WidgetQR.isWidgetStudio)
        guard !ours.isEmpty else {
            if !texts.isEmpty { onForeign() }
            return
        }
        // The same code arrives many times a second: only the first counts.
        isDone = true
        set(running: false)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onRead(ours)
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }
}
