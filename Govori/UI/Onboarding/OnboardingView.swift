import SwiftUI
import AVFoundation
import TinyASR
#if canImport(Translation)
import Translation
#endif

struct OnboardingView: View {
    var permissions: PermissionService
    var audio: AudioCaptureService
    var transcription: TranscriptionService
    @Bindable var settings: SettingsService
    let onComplete: () -> Void

    @State private var step = 0
    private let stepTitles = ["Overview", "Permissions", "Speech Recognition", "Translation", "Hotkeys", "Quick Actions"]
    private var lastStep: Int { stepTitles.count - 1 }
    @State private var quickDictationText = ""
    @State private var quickTestText = "Hola, ¿cómo estás? Hoy vamos a probar las acciones rápidas de EchoAct."
    @State private var hotkeyTestText = ""
    @State private var selectedEngine: TranscriptionEngine = .appleSpeech
    /// Engines that finished loading during this onboarding; selecting one again reactivates it without asking to download.
    @State private var preparedEngines: Set<TranscriptionEngine> = []
    @State private var loadTask: Task<Void, Never>?
    /// The TinyASR language bundle + paragraph setting that is currently loaded (nil until TinyASR was set up).
    @State private var loadedTinyASR: String?
    @AppStorage(TinyASRModel.userDefaultsKey) private var tinyASRModel: String = TinyASRModel.default.rawValue
    @AppStorage(TinyASRModel.languagesKey) private var tinyASRLanguages: String = ""
    @AppStorage(TinyASRModel.paragraphsKey) private var tinyASRParagraphs: Bool = true
    @State private var wantsLLM = false
    @State private var useAppleTranslate = true
    /// Which translation option's settings are shown below the cards (independent of the enable checkboxes).
    @State private var shownTranslationOption: TranslationOption = .apple

    private enum TranslationOption { case apple, llm }
    @State private var showProviderSheet = false
    @State private var llmProvider: LLMProviderConfig?
    @State private var permissionCheckTimer: Timer?
    @State private var langPairStatus: LangPairStatus = .unknown
    @State private var needsDownloadDetail: String?
    @State private var sourceInstalled: Bool = true
    @State private var targetInstalled: Bool = true
    @State private var downloadTrigger: Int = 0
    @State private var downloadSourceLang: String = "auto"
    @State private var downloadTargetLang: String = "en"
    @State private var downloadError: String?
    @State private var testState: TestState = .idle
    @State private var testRecordingTask: Task<Void, Never>?

    private enum TestState: Equatable {
        case idle
        case recording
        case sending
        case success(String)
        case failure(String)
    }

    var body: some View {
        VStack(spacing: 24) {
            Text("Welcome to EchoAct")
                .font(.largeTitle.bold())

            progressIndicator

            TabView(selection: $step) {
                overviewStep.tag(0)
                permissionsStep.tag(1)
                speechEngineStep.tag(2)
                llmProviderStep.tag(3)
                hotkeysStep.tag(4)
                quickActionsStep.tag(5)
            }
            .tabViewStyle(.automatic)
            .frame(height: 540)

            HStack {
                if step > 0 {
                    Button("Back") { step -= 1 }
                }
                Spacer()
                if step == lastStep, let reason = completionBlocker {
                    // Spell out exactly what is missing and offer a way to get there.
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(reason.message)
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.trailing)
                        Button(reason.action) { step = reason.step }
                            .buttonStyle(.link)
                    }
                }
                if step < lastStep {
                    Button("Next") { step += 1 }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Get Started") { completeOnboarding() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canComplete)
                }
            }
        }
        .onChange(of: selectedEngine) { _, _ in
            // A previous engine's test result says nothing about the newly selected one.
            if testState != .recording && testState != .sending { testState = .idle }
        }
        .onChange(of: transcription.parakeetPreparation) { _, new in
            if new == .ready && selectedEngine == .fluidAudio { startLoad() }
        }
        .padding(32)
        .frame(width: 540, height: 810)
        .sheet(isPresented: $showProviderSheet) {
            ProviderEditSheet(
                provider: llmProvider ?? LLMProviderConfig(name: "", baseURL: "https://api.openai.com/v1", apiKey: "", model: "gpt-4o")
            ) { saved in
                llmProvider = saved
                wantsLLM = true // configuring a provider means the user wants to use it
                showProviderSheet = false
            }
        }
        .modifier(TranslationDownloadModifier(
            trigger: downloadTrigger,
            sourceLang: downloadSourceLang,
            targetLang: downloadTargetLang,
            onPrepared: {
                await checkLanguageAvailability()
            },
            onError: { error in
                downloadError = error
            }
        ))
        .task(id: langCheckID) {
            await checkLanguageAvailability()
        }
        .onAppear {
            permissions.checkAllSync()
            startPermissionPolling()
        }
        .onDisappear {
            permissionCheckTimer?.invalidate()
            stopTestRecording()
        }
    }

    private func startPermissionPolling() {
        permissionCheckTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            Task { @MainActor in
                permissions.checkAllSync()
            }
        }
    }

    /// Icon beside the title (rather than above it) to leave more vertical room for the page content.
    /// Shows where the user is in the flow; the dots also jump to a step.
    private var progressIndicator: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(stepTitles.indices, id: \.self) { index in
                    Capsule()
                        .fill(index == step ? Color.accentColor : (index < step ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.25)))
                        .frame(width: index == step ? 28 : 16, height: 6)
                        .onTapGesture { step = index }
                }
            }
            Text("Step \(step + 1) of \(stepTitles.count) · \(stepTitles[step])")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .animation(.easeOut(duration: 0.15), value: step)
    }

    // MARK: - Step 0: Overview

    private var overviewStep: some View {
        VStack(spacing: 18) {
            stepHeader(icon: "sparkles", color: .accentColor, title: "What EchoAct does")
            Text("EchoAct lives in your menu bar and works in every app. Setup takes a minute.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .font(.callout)

            VStack(alignment: .leading, spacing: 14) {
                overviewRow("mic.fill", .red, "Dictate anywhere", "Hold a hotkey, speak, and the text is typed where your cursor is.")
                overviewRow("globe", .blue, "Translate", "Speak in one language and get text in another, on-device with Apple Translate or with your own LLM.")
                overviewRow("bolt.fill", .orange, "Quick actions", "Choose what happens to your words or to copied text: insert, translate, fix or your own prompts.")
                overviewRow("menubar.rectangle", .purple, "Settings and history", "Click the EchoAct icon in the menu bar for Settings, History and recent dictations.")
            }
            .padding(.horizontal, 8)

            Text("Next: permissions, speech engine, translation, hotkeys and quick actions.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private func overviewRow(_ icon: String, _ color: Color, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(color)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func stepHeader(icon: String, color: Color, title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 30))
                .foregroundStyle(color)
            Text(title)
                .font(.title2)
        }
    }

    // MARK: - Step 0: Permissions

    private var permissionsStep: some View {
        VStack(spacing: 16) {
            stepHeader(icon: "lock.shield.fill", color: .blue, title: "Permissions")
            Text("EchoAct needs these permissions to work properly.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            VStack(spacing: 10) {
                permissionRow(
                    icon: "mic.circle.fill",
                    title: "Microphone",
                    subtitle: "Required to transcribe your voice",
                    granted: permissions.microphoneGranted
                ) {
                    Task { await permissions.requestMicrophone(openSettingsIfDenied: true) }
                }

                permissionRow(
                    icon: "accessibility",
                    title: "Accessibility",
                    subtitle: "Required to auto-insert text at your cursor",
                    granted: permissions.accessibilityGranted
                ) {
                    permissions.promptAccessibility()
                }
            }

            if permissions.microphoneGranted && permissions.accessibilityGranted {
                Label("All permissions granted", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.callout)
            }
        }
    }

    private func permissionRow(icon: String, title: String, subtitle: String, granted: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .frame(width: 32)
                .foregroundStyle(granted ? .green : .blue)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.title3)
            } else {
                Button("Grant") { action() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(10)
        .background(granted ? Color.green.opacity(0.05) : Color.clear)
        .contentShape(Rectangle())
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(granted ? Color.green.opacity(0.3) : Color.secondary.opacity(0.3), lineWidth: 1)
        )
    }

    // MARK: - Step 2: Speech Engine

    private var speechEngineStep: some View {
        ScrollView {
        VStack(spacing: 16) {
            stepHeader(icon: "waveform.circle.fill", color: .blue, title: "Speech Recognition")
            Text("Choose how EchoAct transcribes your voice.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            VStack(spacing: 10) {
                engineOption(
                    engine: .appleSpeech,
                    title: "Apple Speech",
                    subtitle: "On-device, no download needed. Uses Apple's built-in speech recognition.",
                    icon: "apple.logo"
                )
                engineOption(
                    engine: .fluidAudio,
                    title: "Parakeet TDT v3",
                    subtitle: "Higher accuracy model. One-time download (~600 MB, plus a small ~6 MB add-on).",
                    icon: "arrow.down.circle"
                )
                engineOption(
                    engine: .tinyASR,
                    title: "TinyASR",
                    subtitle: "Tiny and fast. Shows text live while you speak, adds paragraph breaks, 75 languages. One-time download (~35 MB).",
                    icon: "bolt.circle"
                )
            }

            // Language options only make sense once the engine exists; changing the bundle later asks for its own download.
            if selectedEngine == .tinyASR && preparedEngines.contains(.tinyASR) { tinyASRSetup }
            engineSetupControl

            if selectedEngineReady {
                engineTestSection
            }
        }
        .padding(.horizontal, 4)
        }
    }

    /// Language bundle, optional language restriction and paragraph option for TinyASR, plus load status.
    @ViewBuilder
    private var tinyASRSetup: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Picking another bundle than the loaded one brings back the Download / Use button for it.
            Picker("Languages", selection: $tinyASRModel) {
                ForEach(TinyASRModel.allCases) { model in
                    Text(model.displayName).tag(model.rawValue)
                }
            }

            TextField("Restrict to", text: $tinyASRLanguages, prompt: Text("optional, e.g. en,ru"))
                .help("Restricting avoids similar languages (Russian/Ukrainian) being mixed up. Leave empty to recognize all languages of the selection.")

            Toggle("Paragraph breaks in long dictations", isOn: $tinyASRParagraphs)
        }
        .padding(10)
        .background(Color.secondary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func startLoad() {
        let engine = selectedEngine
        let tinySignature = tinyASRSignature
        loadTask = Task {
            await loadSelectedEngine()
            if transcription.state == .ready && transcription.activeEngine == engine {
                preparedEngines.insert(engine)
                if engine == .tinyASR { loadedTinyASR = tinySignature }
            }
            loadTask = nil
        }
    }

    private func loadSelectedEngine() async {
        // Don't reload if already active with the selected engine
        if transcription.activeEngine == selectedEngine && transcription.state == .ready {
            return
        }
        switch selectedEngine {
        case .fluidAudio:
            await transcription.loadModels(fallbackToAppleSpeech: false)
        case .appleSpeech:
            await transcription.loadAppleSpeech()
        case .tinyASR:
            await transcription.loadTinyASR()
        case .apiProvider:
            break // API provider is configured in Settings, not during onboarding
        }
    }

    // MARK: - Engine Test

    /// Microphone button with a bubble beside it, styled like the floating widget: the bubble first explains the test and is
    /// then replaced by what was recorded, transcribed, or what went wrong.
    @ViewBuilder
    private var engineTestSection: some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                if testState == .recording { stopTestRecording() } else { startTestRecording() }
            } label: {
                Image(systemName: testState == .recording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(testState == .recording ? Color.white : Color.accentColor)
                    .frame(width: 44, height: 44)
                    .background(testState == .recording ? Color.red : Color.accentColor.opacity(0.15), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(testState == .sending)
            .help(testState == .recording ? "Stop and transcribe" : "Record a short test")

            Group {
                switch testState {
                case .idle:
                    Text("Try it out: click the microphone and say something.")
                        .foregroundStyle(.primary.opacity(0.6))
                case .recording:
                    AudioLevelView(levels: audio.audioLevelHistory, sensitivity: 10, fillWidth: true)
                case .sending:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Transcribing...").foregroundStyle(.primary.opacity(0.7))
                    }
                case .success(let text):
                    Text(text)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                case .failure(let error):
                    Text(error)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }
            .font(.system(size: 13))
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .background(.thickMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .shadow(color: .black.opacity(0.1), radius: 4, x: 0, y: 1)
        }
    }

    private func startTestRecording() {
        testState = .recording
        let stream = audio.startRecording()
        testRecordingTask = Task {
            for await _ in stream { }
            let buffers = audio.drainBuffers()
            await processTestBuffers(buffers)
        }
    }

    private func stopTestRecording() {
        audio.stopRecording()
    }

    @MainActor
    private func processTestBuffers(_ buffers: [AVAudioPCMBuffer]) async {
        guard !buffers.isEmpty else {
            testState = .failure("No audio recorded.")
            return
        }
        testState = .sending
        do {
            let result = try await transcription.testLocalTranscription(buffers: buffers)
            testState = .success(result)
        } catch {
            testState = .failure(error.localizedDescription)
        }
    }

    private func engineOption(engine: TranscriptionEngine, title: String, subtitle: String, icon: String) -> some View {
        optionCard(
            title: title, subtitle: subtitle, icon: icon,
            isSelected: selectedEngine == engine, isReady: engineIsReady(engine)
        ) {
            selectedEngine = engine
            // Already downloaded earlier in this onboarding: switch back to it right away (no download needed).
            if preparedEngines.contains(engine) || (engine == .fluidAudio && transcription.parakeetPreparation == .ready) {
                startLoad()
            }
        }
    }

    /// A card with an enable checkbox. Clicking the card (not the checkbox) only shows its settings.
    private func toggleCard(title: String, subtitle: String, icon: String, isShown: Bool, isReady: Bool,
                            isEnabled: Binding<Bool>, showSettings: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Button(action: showSettings) {
                HStack(spacing: 12) {
                    Image(systemName: icon)
                        .font(.title2)
                        .frame(width: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline)
                        Text(subtitle)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Toggle("Enable \(title)", isOn: isEnabled)
                .toggleStyle(.checkbox)
                .labelsHidden()
        }
        .padding(10)
        .background(isShown ? Color.accentColor.opacity(0.1) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(
                    isReady ? Color.green : (isShown ? Color.accentColor : Color.secondary.opacity(0.3)),
                    lineWidth: isReady ? 2 : 1
                )
        )
    }

    /// A selectable card shared by the speech and translation pages: blue when selected, green outline when set up.
    private func optionCard(title: String, subtitle: String, icon: String, isSelected: Bool, isReady: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title2)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.blue)
                }
            }
            .padding(10)
            .background(isSelected ? Color.accentColor.opacity(0.1) : Color.clear)
            .contentShape(Rectangle())
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        isReady ? Color.green : (isSelected ? Color.accentColor : Color.secondary.opacity(0.3)),
                        lineWidth: isReady ? 2 : 1
                    )
            )
        }
        .buttonStyle(.plain)
    }

    /// The engine has been set up during this onboarding (shown as a green outline on its card).
    private func engineIsReady(_ engine: TranscriptionEngine) -> Bool {
        switch engine {
        case .fluidAudio: transcription.parakeetPreparation == .ready
        case .tinyASR: preparedEngines.contains(.tinyASR) && loadedTinyASR == tinyASRSignature
        case .appleSpeech: preparedEngines.contains(.appleSpeech)
        case .apiProvider: false
        }
    }

    // MARK: - Step 3: LLM Provider & Translation

    private var llmProviderStep: some View {
        VStack(spacing: 14) {
            stepHeader(icon: "brain.head.profile.fill", color: .purple, title: "Translation & Smart Processing")

            Text("Tick what you want to use and click a card to see its settings. You can change this later in Settings.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .font(.callout)

            VStack(spacing: 10) {
                toggleCard(
                    title: "Apple Translate",
                    subtitle: "Built-in on-device translation, no API needed.",
                    icon: "globe",
                    isShown: shownTranslationOption == .apple,
                    isReady: useAppleTranslate && langPairStatus == .installed,
                    isEnabled: $useAppleTranslate
                ) { shownTranslationOption = .apple }

                toggleCard(
                    title: "LLM Translation & Smart Processing",
                    subtitle: "An OpenAI-compatible provider enables Smart Fix, custom actions and LLM-powered translation.",
                    icon: "brain.head.profile",
                    isShown: shownTranslationOption == .llm,
                    isReady: wantsLLM && llmProvider != nil,
                    isEnabled: $wantsLLM
                ) { shownTranslationOption = .llm }
            }

            // Clicking a card shows its settings below, like on the speech recognition page; the checkbox enables it.
            if shownTranslationOption == .apple {
                VStack(spacing: 6) {
                    HStack(spacing: 12) {
                        Picker("From", selection: $settings.translationSourceLanguage) {
                            Text("Auto-detect").tag("auto")
                            ForEach(TranslationLanguage.supported) { lang in
                                Text(lang.name).tag(lang.code)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        Picker("To", selection: $settings.translationTargetLanguage) {
                            ForEach(TranslationLanguage.supported) { lang in
                                Text(lang.name).tag(lang.code)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }

                    appleTranslationStatus
                }
            }

            if shownTranslationOption == .llm {
                if let provider = llmProvider {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(provider.name).font(.headline)
                            Text("\(provider.model) · \(provider.baseURL)")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Edit") { showProviderSheet = true }
                    }
                    .padding(8)
                    .background(Color.green.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    Button("Configure Provider") { showProviderSheet = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    // MARK: - Apple Translation Status

    private var langCheckID: String {
        "\(settings.translationSourceLanguage)-\(settings.translationTargetLanguage)"
    }

    @ViewBuilder
    private var appleTranslationStatus: some View {
        let sourceName = settings.translationSourceLanguage == "auto"
            ? "Auto-detect"
            : TranslationLanguage.name(for: settings.translationSourceLanguage)
        let targetName = TranslationLanguage.name(for: settings.translationTargetLanguage)

        switch langPairStatus {
        case .checking:
            HStack(spacing: 6) {
                ProgressView()
                    .scaleEffect(0.6)
                Text("Checking \(sourceName) -> \(targetName)...")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        case .installed:
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.callout)
                Text("\(sourceName) -> \(targetName) is ready.")
                    .font(.callout)
                    .foregroundStyle(.green)
            }
        case .needsDownload:
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                    Text(needsDownloadDetail ?? "\(sourceName) -> \(targetName) needs to be downloaded.")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                HStack(spacing: 12) {
                    Button("Download Languages") { triggerDownload() }
                        .font(.callout)
                    Button("Open System Settings") { openTranslationSettings() }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let downloadError {
                    Text(downloadError)
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            }
        case .unsupported:
            HStack(spacing: 4) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
                Text("\(sourceName) -> \(targetName) is not supported.")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        case .unavailable:
            Text("Apple Translation requires macOS 15 or later.")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .unknown:
            EmptyView()
        }
    }

    private func checkLanguageAvailability() async {
        langPairStatus = .checking
        downloadError = nil
        needsDownloadDetail = nil

        if #available(macOS 15, *) {
            let availability = LanguageAvailability()
            let target = Locale.Language(identifier: settings.translationTargetLanguage)
            let targetName = TranslationLanguage.name(for: settings.translationTargetLanguage)

            let status: LanguageAvailability.Status
            if settings.translationSourceLanguage == "auto" {
                status = (try? await availability.status(for: "Hello world", to: target)) ?? .unsupported
            } else {
                let source = Locale.Language(identifier: settings.translationSourceLanguage)
                status = await availability.status(from: source, to: target)
            }

            switch status {
            case .installed:
                langPairStatus = .installed
            case .supported:
                langPairStatus = .needsDownload
                sourceInstalled = true
                targetInstalled = true

                if settings.translationSourceLanguage != "auto" {
                    let source = Locale.Language(identifier: settings.translationSourceLanguage)
                    let sourceName = TranslationLanguage.name(for: settings.translationSourceLanguage)
                    let english = Locale.Language(identifier: "en")

                    let srcStatus = await availability.status(from: source, to: english)
                    sourceInstalled = srcStatus == .installed

                    let tgtStatus = await availability.status(from: english, to: target)
                    targetInstalled = tgtStatus == .installed

                    if !sourceInstalled && !targetInstalled {
                        needsDownloadDetail = "\(sourceName) and \(targetName) language packs need to be downloaded."
                    } else if !sourceInstalled {
                        needsDownloadDetail = "\(sourceName) language pack needs to be downloaded."
                    } else if !targetInstalled {
                        needsDownloadDetail = "\(targetName) language pack needs to be downloaded."
                    }
                } else {
                    targetInstalled = false
                }
            case .unsupported:
                langPairStatus = .unsupported
            @unknown default:
                langPairStatus = .unsupported
            }
        } else {
            langPairStatus = .unavailable
        }
    }

    private func triggerDownload() {
        downloadError = nil
        let srcLang = settings.translationSourceLanguage
        let tgtLang = settings.translationTargetLanguage

        if srcLang == "auto" || (!sourceInstalled && !targetInstalled) {
            downloadSourceLang = srcLang
            downloadTargetLang = tgtLang
        } else if !sourceInstalled {
            downloadSourceLang = srcLang
            downloadTargetLang = "en"
        } else if !targetInstalled {
            downloadSourceLang = "en"
            downloadTargetLang = tgtLang
        } else {
            downloadSourceLang = srcLang
            downloadTargetLang = tgtLang
        }

        downloadTrigger += 1
    }

    private func openTranslationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Step 3: Hotkeys

    private var dictationHotkey: EchoActConfig.HotkeyBindingConfig {
        settings.hotkeyBindings["dictation"] ?? EchoActConfig.defaultHotkeys["dictation"]!
    }

    private func hotkeyConfig(_ mode: String) -> EchoActConfig.HotkeyBindingConfig {
        settings.hotkeyBindings[mode] ?? EchoActConfig.defaultHotkeys[mode]!
    }

    private func updateHotkey(_ mode: String, _ change: (inout EchoActConfig.HotkeyBindingConfig) -> Void) {
        var config = hotkeyConfig(mode)
        change(&config)
        settings.hotkeyBindings[mode] = config
        settings.save()
        NotificationCenter.default.post(name: NSNotification.Name("HotkeysChanged"), object: nil)
    }

    private var hotkeysStep: some View {
        VStack(spacing: 14) {
            stepHeader(icon: "keyboard.fill", color: .orange, title: "Hotkeys")

            Text("EchoAct listens from the menu bar. Press your hotkey in any app to dictate there; the text is typed where your cursor is.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .font(.callout)

            VStack(spacing: 10) {
                HStack {
                    Text("Dictation")
                        .fontWeight(.medium)
                    Spacer()
                    HotkeyRecorderView(binding: Binding(
                        get: { dictationHotkey.binding },
                        set: { new in updateHotkey("dictation") { $0.binding = new } }
                    ))
                }

                Picker("", selection: Binding(
                    get: { dictationHotkey.activationMode },
                    set: { new in updateHotkey("dictation") { $0.activationMode = new } }
                )) {
                    Text("Push-to-talk").tag(ActivationMode.pushToTalk)
                    Text("Toggle").tag(ActivationMode.toggle)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(dictationHotkey.activationMode == .pushToTalk
                     ? "Push-to-talk: hold the hotkey while you speak, release it to insert the text. Best for short phrases."
                     : "Toggle: press the hotkey once to start, press it again to stop. Best for long dictations, since your hands are free.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))

            VStack(alignment: .leading, spacing: 6) {
                Text("Try it")
                    .fontWeight(.medium)
                TextEditor(text: $hotkeyTestText)
                    .font(.body)
                    .frame(height: 90)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
                    .overlay(alignment: .topLeading) {
                        if hotkeyTestText.isEmpty {
                            Text("Click here, then use the hotkey and speak.")
                                .foregroundStyle(.tertiary)
                                .padding(12)
                                .allowsHitTesting(false)
                        }
                    }
                if !engineLoaded {
                    Label("Set up a speech engine first (Speech Recognition step).", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                } else if !permissions.accessibilityGranted {
                    Label("Without Accessibility access the text is copied instead of typed: press ⌘V to paste it here.", systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Text("Apple Translate, Quick Action and your own actions have their own hotkeys. Change them any time in Settings → Hotkeys.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - Step 5: Quick actions

    private var quickActionsStep: some View {
        VStack(spacing: 14) {
            stepHeader(icon: "bolt.circle.fill", color: .orange, title: "Quick Actions")

            Text("A small menu that appears next to your text, so you decide what happens to it.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .font(.callout)

            VStack(spacing: 12) {
                quickActionRow(
                    mode: "quickAction", title: "Quick Action",
                    text: "Dictate, then pick what to do with the words: insert as-is, translate, or run one of your own actions. Click in the box, press the hotkey and speak.",
                    sample: $quickDictationText,
                    placeholder: "The result of the action you pick appears here."
                )
                Divider()
                quickActionRow(
                    mode: "quickClipboard", title: "Quick Clipboard",
                    text: "Does the same for text you already copied. Select the text below and copy it (⌘C), then press the hotkey and pick an action. The result goes where your cursor is, or to the clipboard if it can't be typed.",
                    sample: $quickTestText,
                    placeholder: ""
                )
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))

            Text("In the menu: arrow keys choose an action, Return runs it, Esc closes it.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Text("Add your own actions with custom prompts in Settings → Actions.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private func quickActionRow(mode: String, title: String, text: String, sample: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).fontWeight(.medium)
                Spacer()
                HotkeyRecorderView(binding: Binding(
                    get: { hotkeyConfig(mode).binding },
                    set: { new in updateHotkey(mode) { $0.binding = new } }
                ))
            }
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: sample)
                .font(.body)
                .frame(height: 56)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
                .overlay(alignment: .topLeading) {
                    if sample.wrappedValue.isEmpty {
                        Text(placeholder)
                            .foregroundStyle(.tertiary)
                            .padding(12)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    // MARK: - Completion

    private var tinyASRSignature: String { "\(tinyASRModel)|\(tinyASRParagraphs)" }

    /// The engine finished loading. Recording and processing (a test or a hotkey dictation) happen on a loaded engine, so they count too.
    private var engineLoaded: Bool {
        switch transcription.state {
        case .ready, .recording, .processing: true
        default: false
        }
    }

    /// The selected engine is loaded; for TinyASR that also means the chosen language bundle and options are the loaded ones.
    private var selectedEngineReady: Bool {
        guard engineLoaded && transcription.activeEngine == selectedEngine else { return false }
        return selectedEngine != .tinyASR || loadedTinyASR == tinyASRSignature
    }

    /// The engine to save: the selected one if it is ready, otherwise any engine the user already set up
    /// (they may have enabled one and then browsed other cards).
    private var engineToSave: TranscriptionEngine? {
        if selectedEngineReady { return selectedEngine }
        if engineLoaded { return transcription.activeEngine }
        return nil
    }

    private var canComplete: Bool { completionBlocker == nil }

    /// Why "Get Started" is disabled, and which step fixes it; nil when onboarding can be completed.
    private var completionBlocker: (message: String, action: String, step: Int)? {
        if !permissions.microphoneGranted {
            return ("Microphone access is required. Grant it on the Permissions step.", "Go to Permissions", 1)
        }
        if engineToSave == nil {
            return ("No speech engine is set up yet. Enable or download one on the Speech Recognition step.", "Go to Speech Recognition", 2)
        }
        return nil
    }

    /// Nothing is downloaded or enabled just by selecting an engine; the user starts it with an explicit button.
    @ViewBuilder
    private var engineSetupControl: some View {
        if selectedEngine == .fluidAudio {
            parakeetSetupControl
        } else {
            let ready = selectedEngineReady
            VStack(spacing: 8) {
                switch transcription.state {
                case .loading:
                    ProgressView(selectedEngine == .appleSpeech ? "Initializing..." : "Downloading and loading the model...")
                case .error(let msg):
                    Text(msg).font(.callout).foregroundStyle(.red)
                    Button("Retry") { startLoad() }
                default:
                    // When ready the engine's card gets a green outline instead of a label.
                    if !ready {
                        Button(setupButtonTitle) { startLoad() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }

    /// Parakeet downloads in the background independently of the selection, so leaving and coming back keeps showing progress.
    @ViewBuilder
    private var parakeetSetupControl: some View {
        VStack(spacing: 8) {
            switch transcription.parakeetPreparation {
            case .idle:
                Button(setupButtonTitle) { transcription.prepareParakeet() }
                    .buttonStyle(.borderedProminent)
            case .preparing:
                ParakeetPluginStatusView(plugin: transcription.parakeetPlugin)
                ProgressView("Downloading Parakeet (add-on, then ~600 MB of models)...")
                // Plugins without cancel support would keep downloading in the background, so only offer it when it works.
                if transcription.parakeetPlugin.status != .installed || transcription.parakeetPlugin.canCancelModelDownload {
                    Button("Cancel download") { transcription.cancelParakeetPreparation() }
                }
            case .failed(let msg):
                Text(msg).font(.callout).foregroundStyle(.red)
                Button("Retry") { transcription.prepareParakeet() }
            case .ready:
                if transcription.state == .ready && transcription.activeEngine == .fluidAudio {
                    EmptyView()
                } else if case .error(let msg) = transcription.state {
                    Text(msg).font(.callout).foregroundStyle(.red)
                } else {
                    ProgressView("Activating...")
                }
            }
        }
    }

    private var setupButtonTitle: String {
        switch selectedEngine {
        case .fluidAudio:
            transcription.parakeetPlugin.isReadyOnDisk ? "Use Parakeet (already downloaded)" : "Download Parakeet (~600 MB)"
        case .tinyASR:
            TinyASRModel(rawValue: tinyASRModel)?.isDownloaded(paragraphs: tinyASRParagraphs) == true
                ? "Use TinyASR (already downloaded)" : "Download TinyASR model (~35 MB)"
        case .appleSpeech, .apiProvider: "Enable Apple Speech"
        }
    }

    private func completeOnboarding() {
        if let engine = engineToSave { settings.transcriptionEngine = engine }
        if wantsLLM, let provider = llmProvider {
            settings.providers.append(provider)
            settings.defaultProviderName = provider.name
            NotificationCenter.default.post(name: NSNotification.Name("LLMProviderChanged"), object: nil)
        }
        settings.save()
        onComplete()
    }
}
