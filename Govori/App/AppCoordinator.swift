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
    private var recordingTask: Task<Void, Never>?
    private var recordingStartTime: Date?
    private var activeMode: String?
    private var toggleRecordingActive: [String: Bool] = [:]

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
        // Quick Clipboard: show quick action popup with clipboard text
        if mode == "quickClipboard" {
            let clipboard = NSPasteboard.general.string(forType: .string) ?? ""
            guard !clipboard.isEmpty else {
                print("Clipboard is empty, nothing to process")
                llm.lastError = "Clipboard is empty."
                return
            }
            quickActionController?.show(text: clipboard)
            return
        }

        // Check if this is a clipboard-only custom action (no recording needed)
        if let action = settings.customActions.first(where: { $0.id.uuidString == mode }),
           !action.needsRecording {
            processClipboardAction(action: action, mode: mode)
            return
        }

        let activationMode: ActivationMode
        if let binding = settings.hotkeyBindings[mode] {
            activationMode = binding.activationMode
        } else if let action = settings.customActions.first(where: { $0.id.uuidString == mode }) {
            activationMode = action.activationMode
        } else { return }

        if activationMode == .toggle {
            let isActive = toggleRecordingActive[mode] ?? false
            if isActive {
                toggleRecordingActive[mode] = false
                stopAndProcess(mode: mode)
            } else {
                toggleRecordingActive[mode] = true
                startRecording(mode: mode)
            }
        } else {
            startRecording(mode: mode)
        }
    }

    func handleHotkeyUp(mode: String) {
        // Ignore key-up for instant actions
        if mode == "quickClipboard" { return }
        if let action = settings.customActions.first(where: { $0.id.uuidString == mode }),
           !action.needsRecording {
            return
        }
        stopAndProcess(mode: mode)
    }

    func showSettings() {
        settingsController?.show()
    }

    func showHistory() {
        historyController?.show()
    }

    private func startRecording(mode: String) {
        // First check: ensure transcription system is ready
        guard case .ready = transcription.state else {
            print("⚠️ Cannot start recording: transcription state is \(transcription.state)")
            return
        }
        
        // Second check: verify microphone permission
        let authStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        
        print("🎤 AVCaptureDevice authorization status: \(authStatus.rawValue) (\(authStatus))")
        
        // If permission was never requested, request it now
        if authStatus == .notDetermined {
            print("ℹ️ Microphone permission not yet requested, requesting now...")
            Task {
                await permissions.requestMicrophone()
                if permissions.microphoneGranted {
                    startRecording(mode: mode)  // Retry after getting permission
                } else {
                    print("❌ User denied microphone permission")
                }
            }
            return
        }
        
        // Update cached permission status
        permissions.checkMicrophone()
        
        guard permissions.microphoneGranted else {
            print("❌ Microphone permission denied (status: \(authStatus)), opening settings")
            permissions.openMicrophoneSettings()
            return
        }

        print("✅ Starting recording for mode: \(mode)")
        activeMode = mode
        recordingStartTime = Date()
        transcription.lastProcessedText = nil
        llm.lastError = nil
        transcription.state = .recording

        let stream = audio.startRecording()
        recordingTask = Task {
            // Consume stream to keep it flowing; actual buffers are collected
            // in AudioCaptureService via thread-safe lock (no @MainActor needed)
            for await _ in stream { }
        }
    }

    private func stopAndProcess(mode: String) {
        guard audio.isRecording else { 
            print("⚠️ stopAndProcess called but not recording")
            // Reset state if we somehow got here without recording
            transcription.state = .ready
            return 
        }
        
        print("🛑 Stopping recording and processing...")
        audio.stopRecording()  // Finishes the stream — do NOT cancel the consumer task

        let task = recordingTask
        recordingTask = nil
        let duration = Date().timeIntervalSince(recordingStartTime ?? Date())

        Task {
            // Wait for the stream consumer to finish draining all buffered audio
            await task?.value

            let buffers = audio.drainBuffers()
            print("📝 Processing \(buffers.count) audio buffers...")
            let text = await transcription.transcribe(buffers: buffers)
            guard let text, !text.isEmpty else { 
                print("⚠️ Transcription returned empty or nil")
                // Reset state to ready if transcription failed or was empty
                await MainActor.run {
                    transcription.state = .ready
                }
                return 
            }

            print("✅ Transcription complete: \"\(text.prefix(50))...\"")

            // Quick Action mode: show popup at cursor instead of processing immediately
            if mode == "quickAction" {
                transcription.lastTranscription = text
                transcription.state = .ready
                quickActionController?.show(text: text)
                return
            }

            // Built-in: Dictation — insert raw text
            if mode == "dictation" {
                transcription.lastTranscription = text
                transcription.lastProcessedText = nil
                transcription.state = .ready
                textInsertion.insert(text: text, autoInsert: settings.autoInsert)

                if !settings.dictationExcludeFromHistory {
                    history.save(
                        text: text,
                        processedText: nil,
                        mode: .dictation,
                        actionDisplayName: "Dictation",
                        language: transcription.detectedLanguage,
                        duration: duration
                    )
                }
                return
            }

            // Built-in: Apple Translate
            if mode == "appleTranslate" {
                print("🌐 Using Apple Translation...")
                let translated = await self.translateWithApple(
                    text: text,
                    sourceLanguage: settings.translationSourceLanguage,
                    targetLanguage: settings.translationTargetLanguage
                )
                let finalText = translated ?? text
                transcription.lastTranscription = text
                transcription.lastProcessedText = translated
                transcription.state = .ready
                textInsertion.insert(text: finalText, autoInsert: settings.autoInsert)

                history.save(
                    text: text,
                    processedText: translated,
                    mode: .translate,
                    actionDisplayName: "Apple Translate",
                    language: transcription.detectedLanguage,
                    duration: duration
                )
                return
            }

            // Custom action via LLM
            guard let action = settings.customActions.first(where: { $0.id.uuidString == mode }) else {
                // Unknown mode — treat as dictation
                transcription.lastTranscription = text
                transcription.lastProcessedText = nil
                transcription.state = .ready
                textInsertion.insert(text: text, autoInsert: settings.autoInsert)
                return
            }

            print("🔄 Processing with action: \(action.name)")
            let processedText = try? await llm.process(
                text: text,
                action: action,
                settings: settings
            )
            print("LLM result: \(processedText?.prefix(50) ?? "nil")")

            let finalText = processedText ?? text
            transcription.lastProcessedText = processedText

            textInsertion.insert(
                text: finalText,
                autoInsert: settings.autoInsert
            )

            if !action.excludeFromHistory {
                history.save(
                    text: text,
                    processedText: processedText,
                    mode: .custom,
                    customActionName: action.name,
                    actionDisplayName: action.name,
                    language: transcription.detectedLanguage,
                    duration: duration
                )
            }
        }
    }

    private func processClipboardAction(action: CustomAction, mode: String) {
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

            textInsertion.insert(text: result, autoInsert: settings.autoInsert)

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
        // Apple Translate built-in mode
        if mode == "appleTranslate" {
            transcription.state = .processing
            let translated = await translateWithApple(
                text: text,
                sourceLanguage: settings.translationSourceLanguage,
                targetLanguage: settings.translationTargetLanguage
            )
            transcription.lastTranscription = text
            transcription.lastProcessedText = translated
            textInsertion.insert(text: translated ?? text, autoInsert: settings.autoInsert)
            transcription.state = .ready
            return
        }

        guard let action = settings.customActions.first(where: { $0.id.uuidString == mode }) else {
            // Dictation or unknown — just insert raw text
            transcription.lastTranscription = text
            transcription.lastProcessedText = nil
            textInsertion.insert(text: text, autoInsert: settings.autoInsert)
            return
        }

        transcription.state = .processing
        let processedText = try? await llm.process(
            text: text,
            action: action,
            settings: settings
        )

        let finalText = processedText ?? text
        transcription.lastTranscription = text
        transcription.lastProcessedText = processedText

        textInsertion.insert(text: finalText, autoInsert: settings.autoInsert)
        transcription.state = .ready
    }
}
