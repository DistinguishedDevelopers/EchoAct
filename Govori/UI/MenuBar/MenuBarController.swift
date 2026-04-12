import AppKit

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private weak var coordinator: AppCoordinator?

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        setupStatusItem()
        buildMenu()
    }

    nonisolated func menuNeedsUpdate(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            buildMenu()
        }
    }

    func updateIcon(for state: TranscriptionState) {
        let button = statusItem.button
        switch state {
        case .recording:
            button?.image = recordingIcon
        default:
            button?.image = statusBarIcon
        }
    }

    // Brand logo with a small red dot in the bottom-right corner for recording state.
    // Rendered as a non-template composite so the dot colour is preserved.
    private lazy var recordingIcon: NSImage = {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { bounds in
            guard let template = NSImage(named: "StatusBarIcon") else { return false }
            template.size = bounds.size

            // Draw the template icon tinted to match the menu bar appearance
            let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let iconColor: NSColor = isDark ? .white : .black

            template.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1.0)
            let ctx = NSGraphicsContext.current!.cgContext
            ctx.setBlendMode(.sourceAtop)
            iconColor.setFill()
            NSBezierPath(rect: bounds).fill()
            ctx.setBlendMode(.normal)

            // Small red dot, bottom-right corner
            let dot: CGFloat = 5
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: NSRect(x: bounds.width - dot, y: 0, width: dot, height: dot)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }()

    func buildMenu() {
        guard let coordinator else { return }
        let menu = NSMenu()

        let recent = coordinator.history.fetchAll(limit: 10)
        if !recent.isEmpty {
            let recentItem = NSMenuItem(title: "Recent", action: nil, keyEquivalent: "")
            let recentMenu = NSMenu()
            for entry in recent {
                let bestText = entry.processedText ?? entry.text
                let preview = String(bestText.prefix(40)) + (bestText.count > 40 ? "..." : "")
                let actionLabel = entry.resolvedActionName
                let item = NSMenuItem(title: "\(actionLabel): \(preview)", action: #selector(copyRecent(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = bestText
                recentMenu.addItem(item)
            }
            recentMenu.addItem(.separator())
            let showAllItem = NSMenuItem(title: "Show All...", action: #selector(openHistory), keyEquivalent: "")
            showAllItem.target = self
            recentMenu.addItem(showAllItem)
            recentItem.submenu = recentMenu
            menu.addItem(recentItem)
            menu.addItem(.separator())
        }

        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let historyItem = NSMenuItem(title: "History", action: #selector(openHistory), keyEquivalent: "")
        historyItem.target = self
        menu.addItem(historyItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit EchoAct", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        menu.delegate = self
        statusItem.menu = menu
    }

    @objc private func copyRecent(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func openSettings() {
        coordinator?.showSettings()
    }

    @objc private func openHistory() {
        coordinator?.showHistory()
    }

    private lazy var statusBarIcon: NSImage? = {
        guard let image = NSImage(named: "StatusBarIcon") else { return nil }
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }()

    private func setupStatusItem() {
        statusItem.button?.image = statusBarIcon
    }
}
