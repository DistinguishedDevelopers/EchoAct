import SwiftUI
import UniformTypeIdentifiers

/// Which screen edge the widget is currently docked to (nil = fully shown).
@MainActor
@Observable
final class WidgetDockState {
    var edge: HorizontalEdge?
}

struct ReactiveWidgetView: View {
    let dockState: WidgetDockState
    let transcription: TranscriptionService
    let audio: AudioCaptureService
    let llm: LLMService
    let settings: SettingsService
    let customActions: [CustomAction]
    @Binding var recentActions: [String]
    @Binding var isExpanded: Bool
    let onCopy: () -> Void
    let onReInsert: () -> Void
    var onReprocess: ((String, String) -> Void)?
    var onFileDrop: ((URL) -> Void)?

    var body: some View {
        WidgetView(
            state: transcription.state,
            audioLevelHistory: audio.audioLevelHistory,
            micSensitivity: CGFloat(settings.micSensitivity),
            lastText: transcription.lastTranscription,
            livePartialText: transcription.livePartialText,
            dockEdge: dockState.edge,
            idleIcon: settings.widgetIdleIcon,
            recordingIcon: settings.widgetRecordingIcon,
            processedText: transcription.lastProcessedText,
            llmError: llm.lastError,
            llmProcessing: llm.isProcessing,
            llmActionName: llm.activeActionName,
            isExpanded: isExpanded,
            customActions: customActions,
            recentActions: recentActions,
            onCopy: onCopy,
            onReInsert: onReInsert,
            onToggleExpand: { isExpanded.toggle() },
            onReprocess: onReprocess,
            onFileDrop: onFileDrop
        )
    }
}

struct WidgetView: View {
    let state: TranscriptionState
    let audioLevelHistory: [Float]
    var micSensitivity: CGFloat = 20
    let lastText: String?
    /// Text recognized so far while recording (streaming engines only).
    var livePartialText: String?
    /// When docked to a screen edge only the status icon is shown, on the side that stays visible.
    var dockEdge: HorizontalEdge?
    /// Custom status icons (emoji or SF Symbol name); empty means the default microphone.
    var idleIcon: String = ""
    var recordingIcon: String = ""
    let processedText: String?
    let llmError: String?
    let llmProcessing: Bool
    let llmActionName: String?
    let isExpanded: Bool
    let customActions: [CustomAction]
    let recentActions: [String]
    let onCopy: () -> Void
    let onReInsert: () -> Void
    let onToggleExpand: () -> Void
    var onReprocess: ((String, String) -> Void)?
    var onFileDrop: ((URL) -> Void)?

    /// The text to display in collapsed view - prefer processed if available
    private var displayText: String? {
        processedText ?? lastText
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let dockEdge {
                HStack {
                    if dockEdge == .leading { Spacer(minLength: 0) }
                    statusIcon
                    if dockEdge == .trailing { Spacer(minLength: 0) }
                }
            } else {
            HStack {
                statusIcon
                Text(statusText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.7))
                Spacer()
                if lastText != nil {
                    Button(action: onToggleExpand) {
                        Image(systemName: isExpanded ? "chevron.up.circle.fill" : "chevron.down.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.primary.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .help(isExpanded ? "Collapse" : "Expand to see full text")
                }
            }

            if case .recording = state {
                AudioLevelView(levels: audioLevelHistory, sensitivity: micSensitivity, fillWidth: true)

                if let livePartialText, !livePartialText.isEmpty {
                    // Show the newest words; the beginning scrolls out as the dictation grows.
                    Text(livePartialText.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: 11))
                        .lineLimit(3)
                        .truncationMode(.head)
                        .foregroundStyle(.primary.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let llmError, !llmProcessing {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.system(size: 10))
                    Text(llmError)
                        .font(.system(size: 10))
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }

            if let lastText {
                if isExpanded {
                    expandedContent(original: lastText, processed: processedText)
                } else {
                    Text(displayText ?? lastText)
                        .font(.system(size: 11))
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .foregroundStyle(.primary.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            }
        }
        .padding(12)
        .frame(width: 280, alignment: .top)
        .background(.thickMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 2)
        .overlay {
            if llmProcessing {
                AnimatedGradientBorder()
            }
        }
        .onDrop(of: [.audio, .movie, .fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            nonisolated(unsafe) let callback = onFileDrop
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    callback?(url)
                }
            }
            return true
        }
    }

    @ViewBuilder
    private func expandedContent(original: String, processed: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let processed {
                textSection(label: "Original:", text: original, isResult: false)

                Divider()

                textSection(label: "Result:", text: processed, isResult: true)
            } else {
                textSection(label: nil, text: original, isResult: true)
            }

            HStack(spacing: 8) {
                Button(action: onCopy) {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.system(size: 11))
                }
                Button(action: onReInsert) {
                    Label("Re-insert", systemImage: "arrow.turn.down.left")
                        .font(.system(size: 11))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
        }
    }

    @ViewBuilder
    private func textSection(label: String?, text: String, isResult: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let label {
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.5))
            }
            if isResult {
                Text(text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(text)
                    .font(.system(size: 11))
                    .foregroundStyle(.primary.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            actionButtons(for: text)
        }
    }

    /// All available actions as (mode, label, icon) tuples
    private var allActions: [(mode: String, label: String, icon: String)] {
        customActions.map { action in
            (action.id.uuidString, action.name, "bolt.fill")
        }
    }

    private func visibleAndOverflowActions() -> (visible: [(mode: String, label: String, icon: String)], overflow: [(mode: String, label: String, icon: String)]) {
        let all = allActions
        if recentActions.isEmpty {
            return (Array(all.prefix(3)), all.count > 3 ? Array(all.dropFirst(3)) : [])
        }
        let recent = recentActions.prefix(3).compactMap { mode in
            all.first { $0.mode == mode }
        }
        let remaining = all.filter { item in !recent.contains { $0.mode == item.mode } }
        return (Array(recent.prefix(3)), remaining)
    }

    @ViewBuilder
    private func actionButtons(for text: String) -> some View {
        let (visible, overflow) = visibleAndOverflowActions()
        HStack(spacing: 4) {
            ForEach(visible, id: \.mode) { item in
                actionPill(label: item.label, icon: item.icon) {
                    onReprocess?(text, item.mode)
                }
            }
            if !overflow.isEmpty {
                Menu {
                    ForEach(overflow, id: \.mode) { item in
                        Button {
                            onReprocess?(text, item.mode)
                        } label: {
                            Label(item.label, systemImage: item.icon)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 10))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.primary.opacity(0.08))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary.opacity(0.7))
                .menuIndicator(.hidden)
            }
        }
    }

    private func actionPill(label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 8))
                Text(label)
                    .font(.system(size: 10))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.primary.opacity(0.08))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary.opacity(0.7))
    }

    @ViewBuilder
    private var statusIcon: some View {
        if llmProcessing {
            Image(systemName: "sparkles")
                .foregroundStyle(.purple)
                .symbolEffect(.pulse)
        } else {
            switch state {
            case .recording:
                if let custom = customIcon(recordingIcon, tint: .red) {
                    custom.symbolEffect(.pulse)
                } else {
                    Image(systemName: "mic.circle.fill")
                        .foregroundStyle(.red)
                        .symbolEffect(.pulse)
                }
            case .processing:
                ProgressView()
                    .scaleEffect(0.6)
            case .error:
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
            default:
                if let custom = customIcon(idleIcon, tint: .secondary) {
                    custom
                } else {
                    Image(systemName: "mic.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// A user-chosen icon: an SF Symbol if the text names one, otherwise the text itself (emoji).
    private func customIcon(_ text: String, tint: Color) -> AnyView? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if NSImage(systemSymbolName: trimmed, accessibilityDescription: nil) != nil {
            return AnyView(Image(systemName: trimmed).foregroundStyle(tint))
        }
        return AnyView(Text(trimmed).font(.system(size: 14)).lineLimit(1).fixedSize())
    }

    private var statusText: String {
        if llmProcessing {
            return "\(llmActionName ?? "Processing")..."
        }
        return switch state {
        case .idle: "Idle"
        case .loading: "Loading model..."
        case .ready: "Ready"
        case .recording: "Recording..."
        case .processing: "Processing..."
        case .error(let msg): msg
        }
    }
}

// MARK: - Animated Gradient Border

struct AnimatedGradientBorder: View {
    @State private var rotation: Double = 0

    private let gradientColors: [Color] = [
        .purple.opacity(0.6),
        .pink.opacity(0.5),
        .orange.opacity(0.4),
        .yellow.opacity(0.3),
        .green.opacity(0.4),
        .blue.opacity(0.5),
        .purple.opacity(0.6),
    ]

    var body: some View {
        RoundedRectangle(cornerRadius: 12)
            .stroke(
                AngularGradient(
                    colors: gradientColors,
                    center: .center,
                    startAngle: .degrees(rotation),
                    endAngle: .degrees(rotation + 360)
                ),
                lineWidth: 2
            )
            .blur(radius: 3)
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(
                        AngularGradient(
                            colors: gradientColors,
                            center: .center,
                            startAngle: .degrees(rotation),
                            endAngle: .degrees(rotation + 360)
                        ),
                        lineWidth: 1
                    )
            }
            .onAppear {
                withAnimation(.linear(duration: 3).repeatForever(autoreverses: false)) {
                    rotation = 360
                }
            }
    }
}

