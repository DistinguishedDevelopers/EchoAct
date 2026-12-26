import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    private weak var window: NSWindow?
    private weak var coordinator: AppCoordinator?
    private let navigation = SettingsNavigation()

    private let toolbarIdentifier = NSToolbar.Identifier("SettingsToolbar")
    private var toolbarItemIdentifiers: [NSToolbarItem.Identifier] {
        SettingsSection.allCases.map { NSToolbarItem.Identifier($0.rawValue) }
    }

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        super.init()
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        Task { @MainActor in
            NSApp.setActivationPolicy(.accessory)
        }
    }


    /// Opens Settings on a given section (also moves the toolbar selection).
    func show(section: SettingsSection) {
        navigation.selectedSection = section
        show()
        window?.toolbar?.selectedItemIdentifier = NSToolbarItem.Identifier(section.rawValue)
    }

    func show() {
        if let window, window.isVisible {
            activateWindow(window)
            return
        }

        guard let coordinator else { return }

        let view = SettingsView(
            settings: coordinator.settings,
            permissions: coordinator.permissions,
            audio: coordinator.audio,
            transcription: coordinator.transcription,
            llm: coordinator.llm,
            server: coordinator.localServer,
            navigation: navigation
        )

        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 450),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "EchoAct Settings"
        newWindow.minSize = NSSize(width: 500, height: 350)
        newWindow.contentView = NSHostingView(rootView: view)
        newWindow.center()
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self

        let toolbar = NSToolbar(identifier: toolbarIdentifier)
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.selectedItemIdentifier = NSToolbarItem.Identifier(navigation.selectedSection.rawValue)
        newWindow.toolbar = toolbar
        newWindow.toolbarStyle = .preference

        self.window = newWindow
        activateWindow(newWindow)
    }

    private func activateWindow(_ window: NSWindow) {
        NSApp.setActivationPolicy(.regular)
        // Plain activation can leave the window behind the frontmost app when opened from the menu bar.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    // MARK: - NSToolbarDelegate

    nonisolated func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        MainActor.assumeIsolated {
            toolbarItemIdentifiers
        }
    }

    nonisolated func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        MainActor.assumeIsolated {
            toolbarItemIdentifiers
        }
    }

    nonisolated func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        MainActor.assumeIsolated {
            toolbarItemIdentifiers
        }
    }

    nonisolated func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        MainActor.assumeIsolated {
            guard let section = SettingsSection.allCases.first(where: { $0.rawValue == itemIdentifier.rawValue }) else {
                return nil
            }

            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = section.rawValue
            item.image = NSImage(systemSymbolName: section.icon, accessibilityDescription: section.rawValue)
            item.target = self
            item.action = #selector(toolbarItemClicked(_:))
            return item
        }
    }

    @objc private func toolbarItemClicked(_ sender: NSToolbarItem) {
        guard let section = SettingsSection.allCases.first(where: { $0.rawValue == sender.itemIdentifier.rawValue }) else { return }
        navigation.selectedSection = section
    }
}
