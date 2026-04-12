import AVFoundation
import AppKit

@MainActor
@Observable
final class PermissionService {
    var microphoneGranted = false
    var accessibilityGranted = false

    func checkAll() async {
        await requestMicrophone()
        checkAccessibility()
    }

    func checkAllSync() {
        checkMicrophone()
        checkAccessibility()
    }

    func requestMicrophone() async {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        
        // If already determined (authorized, denied, or restricted), just update the flag
        if status != .notDetermined {
            microphoneGranted = status == .authorized
            return
        }
        
        // Request access for the first time
        microphoneGranted = await AVCaptureDevice.requestAccess(for: .audio)
    }

    func checkMicrophone() {
        microphoneGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    func checkAccessibility() {
        accessibilityGranted = AXIsProcessTrusted()
    }

    func promptAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func openMicrophoneSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
