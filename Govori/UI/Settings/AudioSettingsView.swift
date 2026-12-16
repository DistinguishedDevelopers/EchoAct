import SwiftUI
import TinyASR
import AVFoundation

struct AudioSettingsView: View {
    var audio: AudioCaptureService
    var transcription: TranscriptionService
    @Bindable var settings: SettingsService
    @AppStorage(TinyASRModel.userDefaultsKey) private var tinyASRModel: String = TinyASRModel.default.rawValue
    @AppStorage(TinyASRModel.languagesKey) private var tinyASRLanguages: String = ""
    @AppStorage(TranscriptionService.liveTextKey) private var liveText: Bool = true
    @AppStorage(TinyASRModel.paragraphsKey) private var tinyASRParagraphs: Bool = true
    @State private var showModelBrowser = false
    @State private var testState: TestState = .idle
    @State private var testRecordingTask: Task<Void, Never>?
    @State private var isPreviewingMic = false
    @State private var micPreviewTask: Task<Void, Never>?

    private enum TestState: Equatable {
        case idle
        case recording
        case sending
        case success(String)
        case failure(String)
    }

    private var selectedProvider: LLMProviderConfig? {
        if let name = settings.transcriptionProviderName {
            return settings.providers.first { $0.name == name }
        }
        return settings.providers.first
    }

    var body: some View {
        Form {
            Section("Microphone") {
                Picker("Input Device", selection: Binding(
                    get: { settings.inputDeviceID ?? "default" },
                    set: {
                        settings.inputDeviceID = $0 == "default" ? nil : $0
                        audio.selectedInputDeviceID = settings.inputDeviceID
                        settings.save()
                    }
                )) {
                    Text("System Default").tag("default")
                    ForEach(audio.availableDevices, id: \.uniqueID) { device in
                        Text(device.localizedName).tag(device.uniqueID)
                    }
                }

                LabeledContent("Level") {
                    HStack(spacing: 8) {
                        AudioLevelView(levels: audio.audioLevelHistory, sensitivity: CGFloat(settings.micSensitivity))
                        Button {
                            toggleMicPreview()
                        } label: {
                            Image(systemName: isPreviewingMic ? "stop.circle.fill" : "mic.circle")
                                .foregroundStyle(isPreviewingMic ? .red : .secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(isPreviewingMic ? "Stop preview" : "Preview mic level")
                    }
                }

                HStack {
                    Text("Sensitivity")
                    Slider(value: $settings.micSensitivity, in: 1...50, step: 1)
                        .onChange(of: settings.micSensitivity) { _, _ in
                            settings.save()
                        }
                }
            }

            Section("Speech Engine") {
                Picker("Engine", selection: $settings.transcriptionEngine) {
                    Text("Parakeet TDT v3 (local)").tag(TranscriptionEngine.fluidAudio)
                    Text("Apple Speech (local)").tag(TranscriptionEngine.appleSpeech)
                    Text("TinyASR (local)").tag(TranscriptionEngine.tinyASR)
                    Text("API Provider (remote)").tag(TranscriptionEngine.apiProvider)
                }
                .onChange(of: settings.transcriptionEngine) { _, _ in
                    settings.save()
                    NotificationCenter.default.post(name: NSNotification.Name("TranscriptionEngineChanged"), object: nil)
                }

                if settings.transcriptionEngine == .fluidAudio {
                    ParakeetPluginStatusView(plugin: transcription.parakeetPlugin)
                    Text("Parakeet is not built into EchoAct. A small add-on (~6 MB) is downloaded the first time you use it, followed by the speech models (~600 MB).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if settings.transcriptionEngine == .tinyASR {
                    Picker("TinyASR languages", selection: $tinyASRModel) {
                        ForEach(TinyASRModel.allCases) { model in
                            Text(model.displayName).tag(model.rawValue)
                        }
                    }
                    .onChange(of: tinyASRModel) { _, _ in
                        NotificationCenter.default.post(name: NSNotification.Name("TranscriptionEngineChanged"), object: nil)
                    }
                    TextField("Restrict to languages", text: $tinyASRLanguages, prompt: Text("e.g. en,ru (empty = all)"))
                        .onSubmit {
                            NotificationCenter.default.post(name: NSNotification.Name("TranscriptionEngineChanged"), object: nil)
                        }
                    Toggle("Paragraph breaks in long dictations", isOn: $tinyASRParagraphs)
                        .onChange(of: tinyASRParagraphs) { _, _ in
                            NotificationCenter.default.post(name: NSNotification.Name("TranscriptionEngineChanged"), object: nil)
                        }
                    Text("The model (~35 MB) is downloaded on first use. Restricting languages avoids similar ones (Russian/Ukrainian) being mixed up.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if settings.transcriptionEngine != .apiProvider {
                    Toggle("Show live text while speaking", isOn: $liveText)
                    Text("Shows your words in the widget as you speak. Turn off to see only the final text after you stop; TinyASR then transcribes the whole recording at once.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                engineStatus
            }

            if settings.transcriptionEngine == .apiProvider {
                Section("API Configuration") {
                    Picker("Provider", selection: Binding(
                        get: { settings.transcriptionProviderName ?? settings.providers.first?.name ?? "" },
                        set: {
                            settings.transcriptionProviderName = $0
                            settings.save()
                            NotificationCenter.default.post(name: NSNotification.Name("TranscriptionEngineChanged"), object: nil)
                        }
                    )) {
                        ForEach(settings.providers) { provider in
                            Text(provider.name).tag(provider.name)
                        }
                    }

                    if settings.providers.isEmpty {
                        Text("No providers configured. Add one in the Providers tab.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    Picker("API Format", selection: $settings.transcriptionAPIFormat) {
                        Text("Whisper (/audio/transcriptions)").tag(TranscriptionAPIFormat.whisper)
                        Text("Chat Completions (multimodal audio)").tag(TranscriptionAPIFormat.chatCompletions)
                        Text("AssemblyAI (upload & transcribe)").tag(TranscriptionAPIFormat.assemblyAI)
                    }
                    .onChange(of: settings.transcriptionAPIFormat) { _, newValue in
                        // Set sensible defaults when switching formats
                        switch newValue {
                        case .chatCompletions:
                            if settings.transcriptionModel == "whisper-1" {
                                settings.transcriptionModel = "google/gemini-2.5-flash"
                            }
                        case .whisper:
                            if settings.transcriptionModel == "google/gemini-2.5-flash" {
                                settings.transcriptionModel = "whisper-1"
                            }
                        case .assemblyAI:
                            break
                        }
                        settings.save()
                        NotificationCenter.default.post(name: NSNotification.Name("TranscriptionEngineChanged"), object: nil)
                    }

                    if settings.transcriptionAPIFormat != .assemblyAI {
                        LabeledContent("Model") {
                            HStack(spacing: 4) {
                                TextField("", text: $settings.transcriptionModel)
                                    .onSubmit {
                                        settings.save()
                                        NotificationCenter.default.post(name: NSNotification.Name("TranscriptionEngineChanged"), object: nil)
                                    }
                                Button {
                                    showModelBrowser = true
                                } label: {
                                    Image(systemName: "list.bullet.rectangle")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .disabled(selectedProvider == nil)
                                .help("Browse available models")
                            }
                        }
                    }

                    if settings.transcriptionAPIFormat == .chatCompletions {
                        LabeledContent("Prompt") {
                            TextField("", text: $settings.transcriptionPrompt, axis: .vertical)
                                .lineLimit(2...4)
                                .onSubmit {
                                    settings.save()
                                    NotificationCenter.default.post(name: NSNotification.Name("TranscriptionEngineChanged"), object: nil)
                                }
                        }
                        Text("This prompt is sent alongside the audio to tell the model what to do. Customize it for specific languages or formatting.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if settings.transcriptionAPIFormat == .assemblyAI {
                        LabeledContent("Speech Model") {
                            Picker("", selection: $settings.assemblyAISpeechModel) {
                                Text("Universal 3 Pro (best for en, es, de, fr, it, pt)").tag("universal-3-pro")
                                Text("Universal 2 (all other languages)").tag("universal-2")
                            }
                            .onChange(of: settings.assemblyAISpeechModel) { _, _ in
                                settings.save()
                                NotificationCenter.default.post(name: NSNotification.Name("TranscriptionEngineChanged"), object: nil)
                            }
                        }

                        Toggle("Automatic Language Detection", isOn: $settings.assemblyAILanguageDetection)
                            .onChange(of: settings.assemblyAILanguageDetection) { _, _ in
                                settings.save()
                                NotificationCenter.default.post(name: NSNotification.Name("TranscriptionEngineChanged"), object: nil)
                            }
                    }

                    apiFormatDescription

                    if let warning = formatProviderMismatchWarning {
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            Section("Test") {
                testSection
            }
        }
        .formStyle(.grouped)
        .onAppear { audio.refreshDevices() }
        .onDisappear { stopMicPreview() }
        .sheet(isPresented: $showModelBrowser) {
            if let provider = selectedProvider {
                ModelBrowserSheet(baseURL: provider.baseURL, apiKey: provider.apiKey) { modelID in
                    settings.transcriptionModel = modelID
                    settings.save()
                    NotificationCenter.default.post(name: NSNotification.Name("TranscriptionEngineChanged"), object: nil)
                    showModelBrowser = false
                }
            }
        }
    }

    // MARK: - Status

    @ViewBuilder
    private var engineStatus: some View {
        switch transcription.state {
        case .ready:
            if let engine = transcription.activeEngine {
                LabeledContent("Status") {
                    Label("Ready (\(engine.rawValue))", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }
        case .loading:
            HStack {
                Text("Loading...")
                ProgressView()
            }
        case .error(let msg):
            Text(msg)
                .foregroundStyle(.red)
                .font(.caption)
        default:
            EmptyView()
        }
    }

    // MARK: - Format / Provider Mismatch Warning

    /// Returns a warning when there's a definite protocol mismatch (AssemblyAI uses a completely different API).
    private var formatProviderMismatchWarning: String? {
        guard let provider = selectedProvider else { return nil }
        let url = provider.baseURL.lowercased()
        let isAssemblyAIEndpoint = url.contains("assemblyai.com") && !url.contains("llm-gateway")

        if settings.transcriptionAPIFormat == .assemblyAI && !isAssemblyAIEndpoint {
            return "The selected provider doesn't appear to be an AssemblyAI endpoint. The AssemblyAI format requires a provider with base URL api.assemblyai.com."
        }
        if settings.transcriptionAPIFormat != .assemblyAI && isAssemblyAIEndpoint {
            return "The AssemblyAI API uses its own protocol. Select the \"AssemblyAI\" format, or use a different provider."
        }
        return nil
    }

    // MARK: - API Format Description

    @ViewBuilder
    private var apiFormatDescription: some View {
        switch settings.transcriptionAPIFormat {
        case .whisper:
            Text("Sends audio to /v1/audio/transcriptions as multipart form data. Works with OpenAI, Groq, and other Whisper-compatible APIs.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .chatCompletions:
            Text("Sends base64-encoded audio via /v1/chat/completions with input_audio content. Works with OpenRouter, Gemini, and other multimodal chat models.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .assemblyAI:
            Text("Uploads audio to AssemblyAI and polls for the transcription result. Supports automatic language detection and multiple speech models. Requires a provider with base URL https://api.assemblyai.com")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Whether the test button should be enabled — engine must be ready (or API provider must be configured).
    private var isTestReady: Bool {
        switch settings.transcriptionEngine {
        case .apiProvider:
            return selectedProvider != nil
        case .fluidAudio, .appleSpeech, .tinyASR:
            return transcription.state == .ready
        }
    }

    private var sendingStatusText: String {
        switch settings.transcriptionEngine {
        case .fluidAudio:
            return "Transcribing locally (Parakeet)..."
        case .appleSpeech:
            return "Transcribing locally (Apple Speech)..."
        case .tinyASR:
            return "Transcribing locally (TinyASR)..."
        case .apiProvider:
            return settings.transcriptionAPIFormat == .assemblyAI ? "Uploading & transcribing..." : "Sending to API..."
        }
    }

    // MARK: - Test Section

    @ViewBuilder
    private var testSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Record a short clip to test your configuration.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                switch testState {
                case .idle, .success, .failure:
                    Button("Record & Test") {
                        startTestRecording()
                    }
                    .disabled(!isTestReady)

                case .recording:
                    Button("Stop & Send") {
                        stopTestRecording()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)

                    AudioLevelView(levels: audio.audioLevelHistory, sensitivity: CGFloat(settings.micSensitivity))

                case .sending:
                    ProgressView()
                        .controlSize(.small)
                    Text(sendingStatusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            switch testState {
            case .success(let text):
                HStack(alignment: .top, spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(text)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.green.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 6))

            case .failure(let error):
                HStack(alignment: .top, spacing: 4) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.red)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.red.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 6))

            default:
                EmptyView()
            }
        }
    }

    // MARK: - Mic Preview

    private func toggleMicPreview() {
        if isPreviewingMic {
            stopMicPreview()
        } else {
            startMicPreview()
        }
    }

    private func startMicPreview() {
        isPreviewingMic = true
        let stream = audio.startRecording()
        micPreviewTask = Task {
            // Consume the stream but discard buffers — we only need the level meter updates
            for await _ in stream {}
            await MainActor.run { isPreviewingMic = false }
        }
    }

    private func stopMicPreview() {
        guard isPreviewingMic else { return }
        audio.stopRecording()
        micPreviewTask?.cancel()
        micPreviewTask = nil
        isPreviewingMic = false
    }

    // MARK: - Test Recording

    private func startTestRecording() {
        stopMicPreview()
        testState = .recording
        let stream = audio.startRecording()

        testRecordingTask = Task {
            // Consume stream (for level meter); actual buffers are collected
            // thread-safely in AudioCaptureService (no @MainActor bottleneck)
            for await _ in stream { }
            let buffers = audio.drainBuffers()
            await processTestBuffers(buffers)
        }
    }

    private func stopTestRecording() {
        audio.stopRecording()
        // The async stream ends, the task collects all buffers and processes them
    }

    @MainActor
    private func processTestBuffers(_ buffers: [AVAudioPCMBuffer]) async {
        guard !buffers.isEmpty else {
            testState = .failure("No audio recorded.")
            return
        }

        testState = .sending

        do {
            let result: String
            switch settings.transcriptionEngine {
            case .apiProvider:
                guard let provider = selectedProvider else {
                    testState = .failure("No provider selected.")
                    return
                }
                let wavData = transcription.encodeWAVForTest(buffers: buffers)
                guard !wavData.isEmpty else {
                    testState = .failure("No audio data captured.")
                    return
                }
                result = try await transcription.testAPITranscription(
                    audioData: wavData,
                    config: provider,
                    model: settings.transcriptionModel,
                    format: settings.transcriptionAPIFormat,
                    prompt: settings.transcriptionPrompt,
                    assemblyAISpeechModel: settings.assemblyAISpeechModel,
                    assemblyAILanguageDetection: settings.assemblyAILanguageDetection
                )
            case .fluidAudio, .appleSpeech, .tinyASR:
                result = try await transcription.testLocalTranscription(buffers: buffers)
            }
            testState = .success(result)
        } catch {
            testState = .failure(error.localizedDescription)
        }
    }
}


/// Shows the progress or failure of downloading the Parakeet plugin (nothing when it is installed or untouched).
struct ParakeetPluginStatusView: View {
    let plugin: ParakeetPluginManager

    var body: some View {
        switch plugin.status {
        case .downloading(let fraction):
            VStack(alignment: .leading, spacing: 4) {
                if let fraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text("Downloading the Parakeet add-on…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
        case .installed, .notInstalled:
            EmptyView()
        }
    }
}
