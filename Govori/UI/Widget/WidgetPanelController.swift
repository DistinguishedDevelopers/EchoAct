import AppKit
import SwiftUI

// MARK: - Panel

/// Panel that starts a window drag itself once the mouse moves a few points while pressed.
/// `isMovableByWindowBackground` stopped working for this panel on recent macOS; clicks still reach the content.
private final class DraggablePanel: NSPanel {
    private var mouseDownLocation: NSPoint?

    /// Allow the panel to rest partly off-screen when docked to a screen edge.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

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
        didSet {
            updatePanelSize()
            updateDockState()
        }
    }
    private var autoCollapseTask: Task<Void, Never>?
    var recentWidgetActions: [String] = []
    var isMouseInside = false

    // Previous-value tracking for service observation
    private var wasLLMProcessing = false
    private var hadLiveText = false
    private var transcriptionEventTask: Task<Void, Never>?

    // Edge docking: when idle the panel slides to the nearest side of the screen, leaving a small tab visible.
    private var isDocked = false
    private var restFrame: NSRect?
    private var dockTask: Task<Void, Never>?
    private let dockState = WidgetDockState()
    private var dockedMouseMonitors: [Any] = []
    private let dockDelay: Duration = .seconds(2)
    private let dockPeekWidth: CGFloat = 36 // 12 pt padding + the whole 16–20 pt status icon + a little margin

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
            _ = coordinator.transcription.state
            _ = coordinator.settings.widgetAutoHide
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
            undock()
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

        updateDockState()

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
        dockTask?.cancel()
        dockTask = nil
        if isDocked { undock() }
        autoCollapseTask?.cancel()
        autoCollapseTask = nil
    }

    func mouseExitedPanel() {
        isMouseInside = false
        if isExpanded {
            scheduleAutoCollapse()
        }
        updateDockState()
    }

    // MARK: - Edge docking

    /// The panel may hide only when nothing is happening and the user is not interacting with it.
    private var canDock: Bool {
        guard let coordinator else { return false }
        switch coordinator.transcription.state {
        case .recording, .processing, .loading, .error: return false
        case .idle, .ready: break
        }
        return coordinator.settings.widgetAutoHide
            && !coordinator.llm.isProcessing
            && !isExpanded
            && !isMouseInside
    }

    /// Reveal the widget when it becomes busy, or schedule hiding when it goes idle.
    private func updateDockState() {
        if canDock {
            guard !isDocked, dockTask == nil else { return }
            dockTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: self?.dockDelay ?? .seconds(2))
                guard !Task.isCancelled, let self else { return }
                self.dockTask = nil
                if self.canDock { self.dock() }
            }
        } else {
            dockTask?.cancel()
            dockTask = nil
            if isDocked { undock() }
        }
    }

    private func dock() {
        guard let panel, !isDocked else { return }
        let screenFrame = (panel.screen ?? NSScreen.main)?.frame ?? panel.frame
        let frame = panel.frame
        var target = frame
        if frame.midX >= screenFrame.midX {
            target.origin.x = screenFrame.maxX - dockPeekWidth        // right edge
            dockState.edge = .trailing
        } else {
            target.origin.x = screenFrame.minX - frame.width + dockPeekWidth // left edge
            dockState.edge = .leading
        }
        restFrame = frame
        isDocked = true
        slide(panel, to: target)
    }

    /// Tracking areas are unreliable for a panel that slides under a stationary pointer or rests partly off-screen,
    /// so also watch the pointer directly: reveal when it reaches the docked tab, and re-hide once it has left.
    private func startWatchingMouse() {
        stopWatchingMouse()
        let check: () -> Void = { [weak self] in
            guard let self, let panel = self.panel else { return }
            let inside = panel.frame.contains(NSEvent.mouseLocation)
            if self.isDocked, inside {
                self.mouseEnteredPanel()
            } else if !self.isDocked, self.isMouseInside, !inside {
                self.mouseExitedPanel()
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { _ in
            Task { @MainActor in check() }
        }) {
            dockedMouseMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { event in
            check()
            return event
        }) {
            dockedMouseMonitors.append(local)
        }
    }

    private func stopWatchingMouse() {
        dockedMouseMonitors.forEach { NSEvent.removeMonitor($0) }
        dockedMouseMonitors.removeAll()
    }

    private func undock() {
        guard let panel, isDocked, let frame = restFrame else { return }
        isDocked = false
        restFrame = nil
        dockState.edge = nil
        slide(panel, to: frame)
    }

    private func slide(_ panel: NSPanel, to frame: NSRect) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(frame, display: true)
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
            dockState: dockState,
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
        startWatchingMouse()
        updateDockState()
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

        var frame = isDocked ? (restFrame ?? panel.frame) : panel.frame
        frame.origin.y += (frame.height - targetHeight)
        frame.size.height = targetHeight
        if isDocked {
            restFrame = frame
            return
        }
        panel.setFrame(frame, display: true, animate: true)
    }

    func hidePanel() {
        dockTask?.cancel()
        dockTask = nil
        isDocked = false
        restFrame = nil
        dockState.edge = nil
        stopWatchingMouse()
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
        coordinator.textInsertion.insert(text: text, autoInsert: true, preserveClipboard: coordinator.settings.preserveClipboard)
    }
}
