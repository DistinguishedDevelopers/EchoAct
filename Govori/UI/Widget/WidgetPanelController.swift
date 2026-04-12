import AppKit
import SwiftUI

@MainActor
@Observable
final class WidgetPanelController {
    private var panel: NSPanel?
    private weak var coordinator: AppCoordinator?
    var isExpanded = false {
        didSet {
            updatePanelSize()
        }
    }
    private var autoCollapseTask: Task<Void, Never>?
    var recentWidgetActions: [String] = [] // mode strings, most recent first, max 3
    private var lastTranscriptionLength = 0
    private var isMouseInside: Bool {
        guard let panel else { return false }
        let mouseLocation = NSEvent.mouseLocation
        return panel.frame.contains(mouseLocation)
    }

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        if coordinator.settings.widgetVisible {
            showPanel()
        }
        
        // Observe transcription changes
        setupTranscriptionObserver()
    }
    
    private func setupTranscriptionObserver() {
        Task { @MainActor [weak self] in
            var previousTranscription: String?
            var previousProcessedText: String?
            var wasLLMProcessing = false

            while !Task.isCancelled {
                guard let self, let coordinator = self.coordinator else { break }

                // Check widget visibility setting
                if coordinator.settings.widgetVisible && self.panel == nil {
                    self.showPanel()
                } else if !coordinator.settings.widgetVisible && self.panel != nil {
                    self.hidePanel()
                }

                let currentTranscription = coordinator.transcription.lastTranscription
                let currentProcessed = coordinator.transcription.lastProcessedText
                let isLLMProcessing = coordinator.llm.isProcessing

                // New transcription arrived
                if currentTranscription != previousTranscription, let text = currentTranscription, !text.isEmpty {
                    previousTranscription = currentTranscription
                    previousProcessedText = nil

                    // Cancel any existing collapse timer
                    self.autoCollapseTask?.cancel()
                    self.autoCollapseTask = nil

                    // Always expand for new transcription
                    self.isExpanded = true

                    // If LLM is not processing (dictation mode), start collapse timer
                    if !isLLMProcessing {
                        self.scheduleAutoCollapse()
                    }
                }

                // LLM just started processing — cancel any collapse timer, stay expanded
                if isLLMProcessing && !wasLLMProcessing {
                    self.autoCollapseTask?.cancel()
                    self.autoCollapseTask = nil
                    if !self.isExpanded {
                        self.isExpanded = true
                    }
                }

                // LLM finished — processed text arrived
                if currentProcessed != previousProcessedText, let processed = currentProcessed, !processed.isEmpty {
                    previousProcessedText = currentProcessed
                    self.updatePanelSize()
                    // Start collapse timer now that we have the result
                    self.autoCollapseTask?.cancel()
                    self.autoCollapseTask = nil
                    self.scheduleAutoCollapse()
                }

                // LLM just finished without producing processed text (error/fallback)
                if !isLLMProcessing && wasLLMProcessing && currentProcessed == nil {
                    self.scheduleAutoCollapse()
                }

                wasLLMProcessing = isLLMProcessing

                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
    
    private func scheduleAutoCollapse() {
        let delay = coordinator?.settings.widgetCollapseDelay ?? 3.0
        guard delay > 0 else { return } // 0 means never auto-collapse
        autoCollapseTask = Task { @MainActor [weak self] in
            do {
                while true {
                    try await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled, let self else { return }

                    // If mouse is hovering, wait until it leaves then restart the 3s timer
                    if self.isMouseInside {
                        while self.isMouseInside && !Task.isCancelled {
                            try await Task.sleep(for: .milliseconds(100))
                        }
                        guard !Task.isCancelled else { return }
                        continue // restart 3s timer after mouse exits
                    }

                    // Mouse is not inside and 3s elapsed — collapse
                    self.isExpanded = false
                    self.autoCollapseTask = nil
                    return
                }
            } catch {
                // Task cancelled
            }
        }
    }

    func showPanel() {
        guard panel == nil, let coordinator else { return }

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 100),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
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
                    // Cancel auto-collapse if user manually toggles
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
        panel.contentView = hostingView
        
        let screen = NSScreen.main?.visibleFrame ?? .zero
        let x = screen.maxX - 300
        let y = screen.maxY - 120
        panel.setFrameOrigin(NSPoint(x: x, y: y))

        panel.orderFrontRegardless()
        self.panel = panel
    }
    
    private func updatePanelSize() {
        guard let panel = panel else { return }
        
        let targetHeight: CGFloat

        if isExpanded {
            let hasProcessedText = coordinator?.transcription.lastProcessedText != nil
            let screenHeight = NSScreen.main?.visibleFrame.height ?? 800
            let maxHeight = screenHeight / 2
            // Use more height when showing both original + processed text
            let preferredHeight: CGFloat = hasProcessedText ? 350 : 250
            targetHeight = min(preferredHeight, maxHeight)
        } else {
            targetHeight = 100
        }
        
        var frame = panel.frame
        let oldHeight = frame.height
        
        // Adjust y position to keep top edge in same place
        frame.origin.y += (oldHeight - targetHeight)
        frame.size.height = targetHeight
        
        panel.setFrame(frame, display: true, animate: true)
    }

    func hidePanel() {
        panel?.close()
        panel = nil
    }

    private func copyLastText() {
        guard let transcription = coordinator?.transcription else { return }
        let text = transcription.lastProcessedText ?? transcription.lastTranscription ?? ""
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func reprocessText(_ text: String, mode: String) {
        guard let coordinator else { return }
        // Track this action as recently used (most recent first, max 3)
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
              let transcription = Optional(coordinator.transcription),
              let text = transcription.lastProcessedText ?? transcription.lastTranscription else { return }
        coordinator.textInsertion.insert(
            text: text,
            autoInsert: true
        )
    }
}

