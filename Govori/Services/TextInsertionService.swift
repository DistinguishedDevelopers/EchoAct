import AppKit
import ApplicationServices

@MainActor
@Observable
final class TextInsertionService {
    var lastInsertionFailed = false

    func insert(text: String, autoInsert: Bool) {
        copyToClipboard(text)

        guard autoInsert else {
            lastInsertionFailed = false
            return
        }

        if !AXIsProcessTrusted() {
            // Prompt user to grant accessibility permission
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            lastInsertionFailed = true
            return
        }

        // Delay to ensure clipboard is committed and any hotkey key-up events have settled
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            self.simulatePaste()
        }
        lastInsertionFailed = false
    }

    private func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func simulatePaste() {
        let source = CGEventSource(stateID: .hidSystemState)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false)
        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }
}
