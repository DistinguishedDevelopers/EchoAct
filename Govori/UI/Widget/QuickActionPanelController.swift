import AppKit
import SwiftUI

/// An NSPanel subclass that never becomes the key window,
/// so clicking buttons in it won't steal focus from the user's app.
private class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class QuickActionPanelController {
    private var panel: NSPanel?
    private weak var coordinator: AppCoordinator?
    private var previousApp: NSRunningApplication?
    private var autoDismissTask: Task<Void, Never>?
    private var selection = QuickActionSelection()
    private var currentActionModes: [String] = []
    private var currentText: String = ""
    private var historyTexts: [String] = []  // [0] = current, [1..] = older history
    private var historyIndex: Int = 0

    /// Modes handled by the panel itself (not the coordinator); the panel stays open after them.
    static let speakMode = "speak"
    static let speakSlowMode = "speakSlow"
    /// Fixed shortcut keys for the read-aloud rows, so they do not shift the letters of other actions.
    static let fixedShortcutLabels: [String: String] = [speakMode: "R", speakSlowMode: "T"]
    private static let fixedShortcutKeyCodes: [Int64: String] = [15: speakMode, 17: speakSlowMode] // R, T

    // CGEventTap for intercepting keyboard events
    private nonisolated(unsafe) var eventTap: CFMachPort?
    private nonisolated(unsafe) var runLoopSource: CFRunLoopSource?

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    func show(text: String) {
        dismiss()
        guard let coordinator else { return }

        // Remember which app had focus
        previousApp = NSWorkspace.shared.frontmostApplication
        selection.selectedIndex = -1
        currentText = text
        selection.displayText = text
        selection.historyPosition = nil

        // Load recent history for left/right navigation
        let recentEntries = coordinator.history.fetchAll(limit: 20)
        historyTexts = [text] + recentEntries.map { $0.processedText ?? $0.text }
        historyIndex = 0

        // Build list of action modes in display order
        currentActionModes = ["dictation", "appleTranslate"]
        for action in coordinator.settings.customActions {
            currentActionModes.append(action.id.uuidString)
        }
        currentActionModes.append(contentsOf: [Self.speakMode, Self.speakSlowMode])

        let view = QuickActionView(
            customActions: coordinator.settings.customActions,
            selection: selection,
            onAction: { [weak self] mode in
                guard let self else { return }
                self.handleAction(text: self.currentText, mode: mode)
            },
            onDismiss: { [weak self] in
                self?.dismiss()
            },
            hasLLMProvider: !coordinator.settings.providers.isEmpty,
            onSetupLLM: { [weak self] in
                self?.dismiss()
                coordinator.showSettings(section: .llmProviders)
            }
        )

        let hostingView = NSHostingView(rootView: view)
        hostingView.setFrameSize(hostingView.fittingSize)

        let panel = NonActivatingPanel(
            contentRect: NSRect(origin: .zero, size: hostingView.fittingSize),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false
        panel.acceptsMouseMovedEvents = true
        panel.contentView = hostingView

        // Position at cursor
        let mouseLocation = NSEvent.mouseLocation
        let panelSize = hostingView.fittingSize
        var origin = NSPoint(
            x: mouseLocation.x - panelSize.width / 2,
            y: mouseLocation.y - panelSize.height - 8
        )

        // Keep on screen
        if let screen = NSScreen.main?.visibleFrame {
            origin.x = max(screen.minX + 4, min(origin.x, screen.maxX - panelSize.width - 4))
            origin.y = max(screen.minY + 4, min(origin.y, screen.maxY - panelSize.height - 4))
        }

        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
        self.panel = panel

        // Install event tap to intercept and consume navigation keys
        installEventTap()

        // Auto-dismiss after 15 seconds if no action taken
        autoDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(15))
            // A cancelled sleep returns early; only dismiss when the full time really passed.
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    private func restartAutoDismiss(seconds: Double) {
        autoDismissTask?.cancel()
        autoDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    func dismiss() {
        SpeechReader.shared.stop()
        autoDismissTask?.cancel()
        autoDismissTask = nil
        removeEventTap()
        panel?.close()
        panel = nil
        previousApp = nil
        currentActionModes = []
        currentText = ""
        historyTexts = []
        historyIndex = 0
    }

    var isVisible: Bool {
        panel != nil
    }

    // MARK: - CGEventTap

    private func installEventTap() {
        let controller = Unmanaged.passUnretained(self).toOpaque()

        let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
            callback: { _, _, event, userInfo -> Unmanaged<CGEvent>? in
                guard let userInfo else { return Unmanaged.passRetained(event) }
                let controller = Unmanaged<QuickActionPanelController>.fromOpaque(userInfo).takeUnretainedValue()
                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

                // Navigation keys
                switch keyCode {
                case 125, 126, 123, 124, 36, 53: // Down, Up, Left, Right, Return, Escape
                    Task { @MainActor in
                        controller.handleKeyCode(UInt16(keyCode))
                    }
                    return nil
                default:
                    break
                }

                // Fixed keys for the read-aloud rows
                if let mode = QuickActionPanelController.fixedShortcutKeyCodes[keyCode] {
                    Task { @MainActor in
                        controller.selectMode(mode)
                    }
                    return nil
                }

                // Quick-select shortcut keys (home row)
                let shortcutKeys: [Int64] = [3, 2, 1, 0, 38, 40, 37, 41] // F D S A J K L ;
                if let index = shortcutKeys.firstIndex(of: keyCode),
                   index < controller.currentActionModes.count,
                   !QuickActionPanelController.fixedShortcutLabels.keys.contains(controller.currentActionModes[index]) {
                    Task { @MainActor in
                        controller.selectAction(at: index)
                    }
                    return nil
                }

                return Unmanaged.passRetained(event)
            },
            userInfo: controller
        )

        guard let tap else {
            print("Failed to create CGEventTap - accessibility permission may be needed")
            return
        }

        self.eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func removeEventTap() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
            }
            CFMachPortInvalidate(tap)
            eventTap = nil
            runLoopSource = nil
        }
    }

    /// Shortcut keys displayed next to each action row
    static let shortcutLabels = ["F", "D", "S", "A", "J", "K", "L", ";"]

    func selectMode(_ mode: String) {
        guard let index = currentActionModes.firstIndex(of: mode) else { return }
        selectAction(at: index)
    }

    func selectAction(at index: Int) {
        guard index >= 0, index < currentActionModes.count, !selection.disabledIndexes.contains(index) else { return }
        let mode = currentActionModes[index]
        handleAction(text: currentText, mode: mode)
    }

    private func handleKeyCode(_ keyCode: UInt16) {
        switch keyCode {
        case 125: // Down arrow
            selection.moveDown()
        case 126: // Up arrow
            selection.moveUp()
        case 123: // Left arrow — older history
            navigateHistory(direction: 1)
        case 124: // Right arrow — newer history
            navigateHistory(direction: -1)
        case 36: // Return/Enter
            if selection.selectedIndex >= 0, selection.selectedIndex < currentActionModes.count,
               !selection.disabledIndexes.contains(selection.selectedIndex) {
                let mode = currentActionModes[selection.selectedIndex]
                handleAction(text: currentText, mode: mode)
            }
        case 53: // Escape
            dismiss()
        default:
            break
        }
    }

    private func navigateHistory(direction: Int) {
        let newIndex = historyIndex + direction
        guard newIndex >= 0, newIndex < historyTexts.count else { return }
        historyIndex = newIndex
        currentText = historyTexts[historyIndex]
        selection.displayText = currentText

        if historyIndex == 0 {
            selection.historyPosition = nil
        } else {
            selection.historyPosition = "\(historyIndex) of \(historyTexts.count - 1) in history"
        }
    }

    // MARK: - Action handling

    private func handleAction(text: String, mode: String) {
        guard let coordinator else { return }

        // Reading aloud keeps the menu open so the text can be heard again or more slowly.
        if mode == Self.speakMode || mode == Self.speakSlowMode {
            print("🔊 Quick menu: \(mode), \(text.count) chars")
            SpeechReader.shared.speak(text, slow: mode == Self.speakSlowMode, voiceID: coordinator.settings.readAloudVoiceID)
            restartAutoDismiss(seconds: 60)
            return
        }
        dismiss()

        if mode == "dictation" {
            coordinator.transcription.lastTranscription = text
            coordinator.transcription.lastProcessedText = nil
            coordinator.transcription.state = .ready
            coordinator.textInsertion.insert(
                text: text,
                autoInsert: coordinator.settings.autoInsert
            )
        } else {
            Task {
                await coordinator.reprocessText(text, mode: mode)
            }
        }
    }
}
