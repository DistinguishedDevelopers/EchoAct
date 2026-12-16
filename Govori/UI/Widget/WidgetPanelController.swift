import AppKit
import SwiftUI

// MARK: - Panel

/// Panel that starts a window drag itself once the mouse moves a few points while pressed.
/// `isMovableByWindowBackground` stopped working for this panel on recent macOS; clicks still reach the content.
private final class DraggablePanel: NSPanel {
    private var mouseDownLocation: NSPoint?

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            mouseDownLocation = event.locationInWindow
        case .leftMouseDragged:
            if let start = mouseDownLocation,
               hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4 {
                mouseDownLocation = nil
                performDrag(with: event)
                return
            }
        case .leftMouseUp:
            mouseDownLocation = nil
        default:
            break
        }
        super.sendEvent(event)
    }
}

/// Hover tracking owner for the hosting view.
private final class HoverTracker: NSObject {
    var onEntered: (() -> Void)?
    var onExited: (() -> Void)?
    @objc func mouseEntered(with event: NSEvent) { onEntered?() }
    @objc func mouseExited(with event: NSEvent) { onExited?() }
}

// MARK: - Controller

@MainActor
@Observable
final class WidgetPanelController {
    private var panel: NSPanel?
    private var hoverTracker: AnyObject?
    private weak var coordinator: AppCoordinator?
    var isExpanded = false {
        didSet { updatePanelSize() }
    }
    private var autoCollapseTask: Task<Void, Never>?
    var recentWidgetActions: [String] = []
    var isMouseInside = false

    // Previous-value tracking for service observation
    private var wasLLMProcessing = false
    private var hadLiveText = false
    private var transcriptionEventTask: Task<Void, Never>?

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        if coordinator.settings.widgetVisible {
            showPanel()
        }
        setupObservers()
    }

    // MARK: - Observation setup

    private func setupObservers() {
        // Typed event stream: transcription changes
        transcriptionEventTask = Task { @MainActor [weak self] in
            guard let coordinator = self?.coordinator else { return }
            for await event in coordinator.transcription.events {
                guard let self else { return }
                self.handleTranscriptionEvent(event)
            }
        }
        // Reactive observation: LLM state + widget visibility
        observeServicesState()
    }

    private func observeServicesState() {
        withObservationTracking {
            guard let coordinator else { return }
            _ = coordinator.llm.isProcessing
            _ = coordinator.settings.widgetVisible
            _ = coordinator.transcription.livePartialText
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleServiceStateChange()
                self?.observeServicesState()
            }
        }
    }

    // MARK: - Event handlers

    private func handleTranscriptionEvent(_ event: TranscriptionEvent) {
        switch event {
        case .newTranscription:
            autoCollapseTask?.cancel()
            autoCollapseTask = nil
            isExpanded = true
            if !(coordinator?.llm.isProcessing ?? false) {
                scheduleAutoCollapse()
            }
        case .processedTextAvailable:
            updatePanelSize()
            autoCollapseTask?.cancel()
            autoCollapseTask = nil
            scheduleAutoCollapse()
        case .processedTextCleared:
            break
        }
    }

    private func handleServiceStateChange() {
        guard let coordinator else { return }

        // Panel visibility
        if coordinator.settings.widgetVisible && panel == nil {
            showPanel()
        } else if !coordinator.settings.widgetVisible && panel != nil {
            hidePanel()
        }

        let isLLMProcessing = coordinator.llm.isProcessing

        if isLLMProcessing && !wasLLMProcessing {
            // LLM just started — cancel any collapse timer, stay expanded
            autoCollapseTask?.cancel()
            autoCollapseTask = nil
            if !isExpanded { isExpanded = true }
        } else if !isLLMProcessing && wasLLMProcessing && coordinator.transcription.lastProcessedText == nil {
            // LLM finished without producing processed text (error/fallback)
            scheduleAutoCollapse()
        }

        wasLLMProcessing = isLLMProcessing

        // Live text appearing / disappearing while recording changes the collapsed panel height.
        let hasLiveText = coordinator.transcription.livePartialText != nil
        if hasLiveText != hadLiveText {
            hadLiveText = hasLiveText
            updatePanelSize()
        }
    }

    // MARK: - Mouse tracking callbacks

    func mouseEnteredPanel() {
        isMouseInside = true
        autoCollapseTask?.cancel()
        autoCollapseTask = nil
    }

    func mouseExitedPanel() {
        isMouseInside = false
        if isExpanded {
            scheduleAutoCollapse()
        }
    }

    // MARK: - Auto-collapse

    private func scheduleAutoCollapse() {
        let delay = coordinator?.settings.widgetCollapseDelay ?? 3.0
        guard delay > 0 else { return }
        autoCollapseTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                if !self.isMouseInside {
                    self.isExpanded = false
                    self.autoCollapseTask = nil
                }
                // If mouse is inside when timer fires, mouseExitedPanel() will reschedule
            } catch {
                // Task cancelled
            }
        }
    }

    // MARK: - Panel lifecycle

    func showPanel() {
        guard panel == nil, let coordinator else { return }

        let contentRect = NSRect(x: 0, y: 0, width: 280, height: 100)
        let styleMask: NSWindow.StyleMask = [.nonactivatingPanel, .titled, .fullSizeContentView]
        let panel = DraggablePanel(contentRect: contentRect, styleMask: styleMask, backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary]
        panel.acceptsMouseMovedEvents = true

        let view = ReactiveWidgetView(
            transcription: coordinator.transcription,
            audio: coordinator.audio,
            llm: coordinator.llm,
            settings: coordinator.settings,
            customActions: coordinator.settings.customActions,
            recentActions: Binding(
                get: { [weak self] in self?.recentWidgetActions ?? [] },
                set: { _ in }
            ),
            isExpanded: Binding(
                get: { [weak self] in self?.isExpanded ?? false },
                set: { [weak self] newValue in
                    print("🖱️ Manual toggle: \(newValue)")
                    self?.autoCollapseTask?.cancel()
                    self?.autoCollapseTask = nil
                    self?.isExpanded = newValue
                }
            ),
            onCopy: { [weak self] in self?.copyLastText() },
            onReInsert: { [weak self] in self?.reInsertLastText() },
            onReprocess: { [weak self] text, mode in self?.reprocessText(text, mode: mode) },
            onFileDrop: { [weak self] url in
                Task {
                    _ = await self?.coordinator?.transcription.transcribeFile(url: url)
                }
            }
        )

        let hostingView = NSHostingView(rootView: view)
        let tracker = HoverTracker()
        tracker.onEntered = { [weak self] in self?.mouseEnteredPanel() }
        tracker.onExited = { [weak self] in self?.mouseExitedPanel() }
        hostingView.addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: tracker,
            userInfo: nil
        ))
        hoverTracker = tracker // the tracking area does not retain its owner
        panel.contentView = hostingView

        let screen = NSScreen.main?.visibleFrame ?? .zero
        panel.setFrameOrigin(NSPoint(x: screen.maxX - 300, y: screen.maxY - 120))
        panel.orderFrontRegardless()
        self.panel = panel
    }

    private func updatePanelSize() {
        guard let panel else { return }

        let targetHeight: CGFloat
        if isExpanded {
            let hasProcessedText = coordinator?.transcription.lastProcessedText != nil
            let screenHeight = NSScreen.main?.visibleFrame.height ?? 800
            let preferredHeight: CGFloat = hasProcessedText ? 350 : 250
            targetHeight = min(preferredHeight, screenHeight / 2)
        } else {
            // Taller while streaming text is shown during recording
            targetHeight = coordinator?.transcription.livePartialText != nil ? 150 : 100
        }

        var frame = panel.frame
        frame.origin.y += (frame.height - targetHeight)
        frame.size.height = targetHeight
        panel.setFrame(frame, display: true, animate: true)
    }

    func hidePanel() {
        panel?.close()
        panel = nil
    }

    // MARK: - Actions

    private func copyLastText() {
        guard let transcription = coordinator?.transcription else { return }
        let text = transcription.lastProcessedText ?? transcription.lastTranscription ?? ""
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func reprocessText(_ text: String, mode: String) {
        guard let coordinator else { return }
        recentWidgetActions.removeAll { $0 == mode }
        recentWidgetActions.insert(mode, at: 0)
        if recentWidgetActions.count > 3 {
            recentWidgetActions = Array(recentWidgetActions.prefix(3))
        }
        Task {
            await coordinator.reprocessText(text, mode: mode)
        }
    }

    private func reInsertLastText() {
        guard let coordinator,
              let text = coordinator.transcription.lastProcessedText ?? coordinator.transcription.lastTranscription else { return }
        coordinator.textInsertion.insert(text: text, autoInsert: true)
    }
}
