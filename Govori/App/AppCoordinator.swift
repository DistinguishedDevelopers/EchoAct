import AppKit
import AVFoundation

extension AVAuthorizationStatus: @retroactive CustomStringConvertible {
    public var description: String {
        switch self {
        case .notDetermined: return "notDetermined"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .authorized: return "authorized"
        @unknown default: return "unknown(\(rawValue))"
        }
    }
}

@MainActor
final class AppCoordinator {
    let settings = SettingsService()
    let permissions = PermissionService()
    let audio = AudioCaptureService()
    let transcription = TranscriptionService()
    let hotkeys = HotkeyService()
    let textInsertion = TextInsertionService()
    let llm = LLMService()
    let history = HistoryService()
    private let appleTranslation: Any? = {
        if #available(macOS 26, *) {
            return AppleTranslationService()
        }
        return nil
    }()

    private var menuBarController: MenuBarController?
    private var widgetController: WidgetPanelController?
    private var quickActionController: QuickActionPanelController?
    private var settingsController: SettingsWindowController?
    private var historyController: HistoryWindowController?
    private var onboardingController: OnboardingWindowController?
    private var activeSession: RecordingSession?
    private(set) lazy var localServer = LocalTranscriptionServer { [weak self] url in
        guard let self else { throw TranscriptionError.modelNotLoaded }
        return try await self.transcription.transcribeForServer(url: url)
    }
    private var toggleRecordingActive: [ModeID: Bool] = [:]

    func start() {
        menuBarController = MenuBarController(coordinator: self)
        widgetController = WidgetPanelController(coordinator: self)
        quickActionController = QuickActionPanelController(coordinator: self)
        settingsController = SettingsWindowController(coordinator: self)
        historyController = HistoryWindowController(coordinator: self)

        // Apply saved input device selection
        audio.selectedInputDeviceID = settings.inputDeviceID

        if let providerName = settings.defaultProviderName,
           let config = settings.providers.first(where: { $0.name == providerName }) {
            llm.configureProvider(from: config)
        }

        hotkeys.onHotkeyDown = { [weak self] mode in self?.handleHotkeyDown(mode: mode) }
        hotkeys.onHotkeyUp = { [weak self] mode in self?.handleHotkeyUp(mode: mode) }
        hotkeys.registerHotkeys(from: settings)
        
        // Listen for hotkey changes and re-register
        NotificationCenter.default.addObserver(
            forName: NSNotification.Name("HotkeysChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                print("🔄 Hotkeys changed, re-registering...")
                self.hotkeys.registerHotkeys(from: self.settings)
            }
        }

        applyLocalServerSettings()
        NotificationCenter.default.addObserver(
            forName: NSNotification.Name("LocalServerChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.applyLocalServerSettings() }
        }

        // Listen for LLM provider changes
        NotificationCenter.default.addObserver(
            forName: NSNotification.Name("LLMProviderChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if let name = self.settings.defaultProviderName,
                   let config = self.settings.providers.first(where: { $0.name == name }) {
                    print("🔌 Reconfiguring default LLM provider: \(name)")
                    self.llm.configureProvider(from: config)
                }
            }
        }

        // Listen for transcription engine changes
        NotificationCenter.default.addObserver(
            forName: NSNotification.Name("TranscriptionEngineChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                print("🔄 Transcription engine changed, reloading...")
                await self.loadTranscriptionEngine()
            }
        }

        if !UserDefaults.standard.bool(forKey: "onboardingCompleted") {
            onboardingController = OnboardingWindowController()
            onboardingController?.show(permissions: permissions, audio: audio, transcription: transcription, settings: settings) { [weak self] in
                guard let self else { return }
                self.onboardingController = nil
                // Reconfigure LLM provider if one was added during onboarding
                if let name = self.settings.defaultProviderName,
                   let config = self.settings.providers.first(where: { $0.name == name }) {
                    self.llm.configureProvider(from: config)
                }
            }
        } else {
            Task {
                await permissions.checkAll()
                await loadTranscriptionEngine()
            }
        }

        observeTranscriptionState()
    }

    private func observeTranscriptionState() {
        withObservationTracking {
            menuBarController?.updateIcon(for: transcription.state)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeTranscriptionState()
            }
        }
    }

    func loadTranscriptionEngine() async {
        switch settings.transcriptionEngine {
        case .fluidAudio:
            await transcription.loadModels()
        case .appleSpeech:
            await transcription.loadAppleSpeech()
        case .tinyASR:
            await transcription.loadTinyASR()
        case .apiProvider:
            let model = settings.transcriptionModel
            let format = settings.transcriptionAPIFormat
            let prompt = settings.transcriptionPrompt
            let aaiModel = settings.assemblyAISpeechModel
            let aaiLangDetect = settings.assemblyAILanguageDetection
            if let providerName = settings.transcriptionProviderName,
               let config = settings.providers.first(where: { $0.name == providerName }) {
                transcription.loadAPIProvider(config: config, model: model, format: format, prompt: prompt, assemblyAISpeechModel: aaiModel, assemblyAILanguageDetection: aaiLangDetect)
            } else if let config = settings.providers.first {
                transcription.loadAPIProvider(config: config, model: model, format: format, prompt: prompt, assemblyAISpeechModel: aaiModel, assemblyAILanguageDetection: aaiLangDetect)
            } else {
                transcription.state = .error("No provider configured for API transcription.")
            }
        }
    }

    func handleHotkeyDown(mode: String) {
        guard let modeID = ModeID.resolve(from: mode, settings: settings) else { return }

        if modeID == .quickClipboard {
            let clipboard = NSPasteboard.general.string(forType: .string) ?? ""
            guard !clipboard.isEmpty else {
                print("Clipboard is empty, nothing to process")
                llm.lastError = "Clipboard is empty."
                return
            }
            quickActionController?.show(text: clipboard)
            return
        }

        if case .custom(let action) = modeID, !action.needsRecording {
            processClipboardAction(action: action)
            return
        }

        if modeID.activationMode(settings: settings) == .toggle {
            let isActive = toggleRecordingActive[modeID] ?? false
            if isActive {
                toggleRecordingActive[modeID] = false
                stopAndProcess(modeID: modeID)
            } else {
                toggleRecordingActive[modeID] = true
                startRecording(modeID: modeID)
            }
        } else {
            startRecording(modeID: modeID)
        }
    }

    func handleHotkeyUp(mode: String) {
        guard let modeID = ModeID.resolve(from: mode, settings: settings) else { return }
        guard modeID.needsRecording else { return }
        stopAndProcess(modeID: modeID)
    }

    /// Starts, restarts or stops the local network server to match the settings.
    func applyLocalServerSettings() {
        guard settings.localServerEnabled else {
            localServer.stop()
            return
        }
        if settings.localServerToken.isEmpty { settings.localServerToken = LocalTranscriptionServer.generateToken() }
        let port = UInt16(clamping: settings.localServerPort)
        localServer.start(port: port, token: settings.localServerToken)
    }

    func showSettings() {
        settingsController?.show()
    }

    func showSettings(section: SettingsSection) {
        settingsController?.show(section: section)
    }

    func showHistory() {
        historyController?.show()
    }

    private func startRecording(modeID: ModeID) {
        guard case .ready = transcription.state else {
            print("⚠️ Cannot start recording: transcription state is \(transcription.state)")
            return
        }

        let session = RecordingSession(audio: audio, permissions: permissions)
        activeSession = session

        Task {
            // Every local engine shows live text while the user speaks (TinyASR also produces its final text that way).
            let streaming = transcription.showsLiveText
            if streaming { await transcription.beginStreaming() }

            var onBuffer: (@MainActor (SendableAudioBuffer) -> Void)?
            if streaming {
                onBuffer = { [transcription] buffer in
                    transcription.feedStreaming(buffer)
                }
            }
            let started = await session.start(onBuffer: onBuffer)
            guard started else {
                activeSession = nil
                if streaming { transcription.cancelStreaming() }
                return
            }
            print("✅ Starting recording for mode: \(modeID.stringID)")
            transcription.lastProcessedText = nil
            llm.lastError = nil
            transcription.state = .recording
        }
    }

    private func stopAndProcess(modeID: ModeID) {
        guard let session = activeSession else {
            print("⚠️ stopAndProcess called but no active session")
            transcription.state = .ready
            return
        }
        activeSession = nil

        Task {
            guard let result = await session.finish() else {
                print("⚠️ stopAndProcess: session was not recording")
                transcription.cancelStreaming()
                transcription.state = .ready
                return
            }

            print("📝 Processing \(result.buffers.count) audio buffers...")
            let text = await transcription.transcribe(buffers: result.buffers)
            guard let text, !text.isEmpty else {
                print("⚠️ Transcription returned empty or nil")
                await MainActor.run {
                    transcription.state = .ready
                }
                return
            }

            print("✅ Transcription complete: \"\(text.prefix(50))...\"")
            await modeID.handler.handle(text: text, context: makeContext(duration: result.duration))
        }
    }

    private func processClipboardAction(action: CustomAction) {
        let clipboard = NSPasteboard.general.string(forType: .string) ?? ""
        guard !clipboard.isEmpty else {
            print("⚠️ Clipboard is empty, nothing to process")
            llm.lastError = "Clipboard is empty."
            return
        }

        print("📋 Processing clipboard action: \(action.name)")
        transcription.state = .processing

        Task {
            let rendered = action.renderedPrompt(
                transcription: "",
                language: "unknown",
                clipboard: clipboard,
                targetLanguage: settings.translationTargetLanguage
            )

            guard let providerConfig = settings.resolveProvider(name: action.providerOverride) else {
                print("❌ No LLM provider configured")
                llm.lastError = "No LLM provider configured."
                transcription.state = .ready
                return
            }

            llm.activeActionName = action.name
            llm.isProcessing = true

            let provider = OpenAICompatibleProvider(config: providerConfig)
            let result: String
            do {
                result = try await provider.process(
                    systemPrompt: "You are a helpful assistant.",
                    userMessage: rendered
                )
                llm.lastError = nil
            } catch {
                print("❌ Clipboard action failed: \(error.localizedDescription)")
                llm.lastError = error.localizedDescription
                llm.isProcessing = false
                llm.activeActionName = nil
                transcription.state = .ready
                return
            }

            llm.isProcessing = false
            llm.activeActionName = nil

            transcription.lastTranscription = clipboard
            transcription.lastProcessedText = result

            textInsertion.insert(text: result, autoInsert: settings.autoInsert, preserveClipboard: settings.preserveClipboard)

            if !action.excludeFromHistory {
                history.save(
                    text: clipboard,
                    processedText: result,
                    mode: .custom,
                    customActionName: action.name,
                    actionDisplayName: action.name,
                    language: nil,
                    duration: 0
                )
            }

            transcription.state = .ready
        }
    }

    private func translateWithApple(text: String, sourceLanguage: String?, targetLanguage: String) async -> String? {
        guard #available(macOS 26, *), let service = appleTranslation as? AppleTranslationService else {
            llm.lastError = "Apple Translation requires macOS 26 or later."
            return nil
        }
        do {
            print("Using Apple Translation (\(sourceLanguage ?? "auto") -> \(targetLanguage))...")
            let result = try await service.translate(
                text: text,
                sourceLanguage: sourceLanguage,
                targetLanguage: targetLanguage
            )
            print("Apple Translation result: \(result.prefix(50))")
            llm.lastError = nil
            return result
        } catch {
            print("Apple Translation failed: \(error.localizedDescription)")
            llm.lastError = error.localizedDescription
            return nil
        }
    }

    func reprocessText(_ text: String, mode: String) async {
        guard let modeID = ModeID.resolve(from: mode, settings: settings) else { return }
        transcription.state = .processing
        await modeID.handler.handle(text: text, context: makeContext(duration: 0, saveHistory: false))
    }

    private func makeContext(duration: TimeInterval, saveHistory: Bool = true) -> ModeContext {
        ModeContext(
            transcription: transcription,
            textInsertion: textInsertion,
            history: saveHistory ? history : nil,
            llm: llm,
            settings: settings,
            quickActionController: quickActionController,
            translate: { [weak self] text, sourceLanguage, targetLanguage in
                await self?.translateWithApple(text: text, sourceLanguage: sourceLanguage, targetLanguage: targetLanguage)
            },
            duration: duration
        )
    }
}
