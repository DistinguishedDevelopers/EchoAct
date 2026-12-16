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

    func requestMicrophone(openSettingsIfDenied: Bool = false) async {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        
        // If already determined (authorized, denied, or restricted), just update the flag
        if status != .notDetermined {
            microphoneGranted = status == .authorized
            // macOS never shows the prompt again once the user has answered, so send them to the setting instead.
            if !microphoneGranted && openSettingsIfDenied { openMicrophoneSettings() }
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
        // The system prompt is not shown when a stale entry exists or after it was dismissed once; in that case
        // nothing visible happens, so also open the Accessibility pane where the user can enable EchoAct.
        Task {
            try? await Task.sleep(for: .seconds(1))
            checkAccessibility()
            if !accessibilityGranted { openAccessibilitySettings() }
        }
    }

    func openMicrophoneSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
