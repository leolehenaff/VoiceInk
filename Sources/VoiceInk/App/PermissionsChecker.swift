import AVFoundation
@preconcurrency import ApplicationServices
import AppKit
@preconcurrency import Combine

@MainActor
final class PermissionsChecker: ObservableObject {
    @Published var microphoneGranted = false
    @Published var accessibilityGranted = false

    private var pollTimer: AnyCancellable?

    init() {
        updateMicrophoneStatus()
        accessibilityGranted = AXIsProcessTrusted()
        startPollingAccessibility()
    }

    deinit {
        pollTimer?.cancel()
    }

    // MARK: - Microphone

    func requestMicrophone() async {
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        microphoneGranted = granted
    }

    private func updateMicrophoneStatus() {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        microphoneGranted = status == .authorized
    }

    // MARK: - Accessibility

    func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeRetainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    private func startPollingAccessibility() {
        pollTimer = Timer.publish(every: 1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.accessibilityGranted = AXIsProcessTrusted()
            }
    }

    // MARK: - Convenience

    var allGranted: Bool {
        microphoneGranted && accessibilityGranted
    }
}
