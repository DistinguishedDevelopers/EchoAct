import AppKit
import ApplicationServices

/// A full copy of a pasteboard's contents (every item, every type) that can be put back later.
///
/// Used to give the user their previous clipboard back after EchoAct has pasted dictated text through it.
struct ClipboardSnapshot {
    private let items: [[(type: NSPasteboard.PasteboardType, data: Data)]]
    private let changeCount: Int

    init(pasteboard: NSPasteboard = .general) {
        changeCount = pasteboard.changeCount
        items = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in
                item.data(forType: type).map { (type: type, data: $0) }
            }
        }
    }

    var isEmpty: Bool { items.allSatisfy(\.isEmpty) }

    /// Puts the snapshot back, but only if the pasteboard was modified exactly once since the snapshot
    /// (our own write of the dictated text). If anything else touched it, the user has copied something
    /// new in the meantime and it must not be overwritten.
    /// - Returns: `true` if the snapshot was restored.
    @discardableResult
    func restore(to pasteboard: NSPasteboard = .general) -> Bool {
        guard pasteboard.changeCount == changeCount + 1 else { return false }
        pasteboard.clearContents()
        let restored = items.filter { !$0.isEmpty }.map { entries -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for entry in entries { item.setData(entry.data, forType: entry.type) }
            return item
        }
        if !restored.isEmpty { pasteboard.writeObjects(restored) }
        return true
    }
}

@MainActor
@Observable
final class TextInsertionService {
    var lastInsertionFailed = false

    /// - Parameter preserveClipboard: when pasting (`autoInsert`), put the user's previous clipboard back afterwards.
    ///   Has no effect when `autoInsert` is off, since then the text is meant to stay on the clipboard.
    func insert(text: String, autoInsert: Bool, preserveClipboard: Bool = false) {
        let snapshot = (autoInsert && preserveClipboard) ? ClipboardSnapshot() : nil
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
            // Give the target app time to read the clipboard before it is restored.
            if let snapshot {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    snapshot.restore()
                }
            }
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
