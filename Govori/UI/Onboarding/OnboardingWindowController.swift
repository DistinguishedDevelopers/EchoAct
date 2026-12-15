import AppKit
import SwiftUI

@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?

    func show(permissions: PermissionService, audio: AudioCaptureService, transcription: TranscriptionService, settings: SettingsService, onComplete: @escaping () -> Void) {
        let view = OnboardingView(
            permissions: permissions,
            audio: audio,
            transcription: transcription,
            settings: settings,
            onComplete: { [weak self] in
                self?.window?.close()
                self?.window = nil
                UserDefaults.standard.set(true, forKey: "onboardingCompleted")
                onComplete()
            }
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 680),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Welcome to EchoAct"
        window.contentView = NSHostingView(rootView: view)
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.window = window

        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSRunningApplication.current.activate()
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        Task { @MainActor in
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
