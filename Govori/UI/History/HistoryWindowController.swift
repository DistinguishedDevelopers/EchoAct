import AppKit
import SwiftUI

@MainActor
final class HistoryWindowController {
    private weak var window: NSWindow?  // Make this weak, not just the type
    private weak var coordinator: AppCoordinator?

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    func show() {
        // Check if window still exists and is visible
        // Use optional chaining to safely access isVisible
        if window?.isVisible == true {
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        
        // Window was closed/deallocated or doesn't exist, create new one
        guard let coordinator else { return }
        
        let view = HistoryView(
            history: coordinator.history,
            textInsertion: coordinator.textInsertion,
            settings: coordinator.settings,
            accessibilityGranted: coordinator.permissions.accessibilityGranted
        )
        
        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "EchoAct History"
        newWindow.contentView = NSHostingView(rootView: view)
        newWindow.center()
        newWindow.isReleasedWhenClosed = false  // Keep window alive so we can track it
        newWindow.makeKeyAndOrderFront(nil)
        
        self.window = newWindow
        NSApp.activate(ignoringOtherApps: true)
    }
}

