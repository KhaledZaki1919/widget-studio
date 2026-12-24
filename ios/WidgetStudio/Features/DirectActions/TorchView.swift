import AVFoundation
import SwiftUI

/// The torch, switched on by a widget tap without a Shortcut (ADR-044). iOS turns it off when the app
/// leaves the screen, which the footer says.
struct TorchView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isOn = false
    @State private var isMissing = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Button { set(!isOn) } label: {
                    Image(systemName: isOn ? "flashlight.on.fill" : "flashlight.off.fill")
                        .font(.system(size: 56))
                        .frame(width: 140, height: 140)
                        .foregroundStyle(isOn ? Color.black : Color.primary)
                        .background(Circle().fill(isOn ? Color.yellow : Color(uiColor: .secondarySystemFill)))
                }
                .accessibilityLabel(Text("action.torch.title"))
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .accessibilityIdentifier("ax.torch.toggle")
                .disabled(isMissing)
                Text(isMissing ? "action.torch.missing" : "action.torch.footer")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .navigationTitle("action.torch.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("common.done") { dismiss() } }
            }
        }
        .onAppear { set(true) }
        .onDisappear { set(false) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in set(false) }
    }

    private func set(_ on: Bool) {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch, (try? device.lockForConfiguration()) != nil else {
            isMissing = true
            return
        }
        defer { device.unlockForConfiguration() }
        device.torchMode = on ? .on : .off
        isOn = on
    }
}
