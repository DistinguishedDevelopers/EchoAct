import Foundation

struct EchoActConfig: Codable {
    var hotkeyBindings: [String: HotkeyBindingConfig] = Self.defaultHotkeys
    var providers: [LLMProviderConfig] = []
    var customActions: [CustomAction] = []
    var defaultProviderName: String?
    var transcriptionProviderName: String?
    var transcriptionModel: String = "whisper-1"
    var transcriptionAPIFormat: String = "Whisper"
    var transcriptionPrompt: String = "Transcribe this audio accurately. Return only the transcription, nothing else."
    var transcriptionEngine: String?
    var assemblyAISpeechModel: String?
    var assemblyAILanguageDetection: Bool?
    var inputDeviceID: String?
    var micSensitivity: Float?
    var translationSourceLanguage: String = "es"
    var translationTargetLanguage: String = "en"
    var dictationExcludeFromHistory: Bool = false
    var actionsSeeded: Bool = false

    // Legacy fields kept for migration / backward-compat decoding only
    var translatePrompt: String?
    var smartFixPrompt: String?
    var translateProviderName: String?
    var smartFixProviderName: String?
    var translateExcludeFromHistory: Bool?
    var smartFixExcludeFromHistory: Bool?
    var translationEngine: String?

    static let defaultTranslatePrompt = "Please translate the text below into {{targetLanguage}}. Return only the translated text, nothing else.\n\n{{transcription}}"
    static let defaultSmartFixPrompt = "Fix the grammar and style of the following text. Preserve the original language. Output only the corrected text, nothing else.\n\n{{transcription}}"

    struct HotkeyBindingConfig: Codable {
        var binding: HotkeyBinding
        var activationMode: ActivationMode
    }

    static let defaultHotkeys: [String: HotkeyBindingConfig] = [
        "dictation": HotkeyBindingConfig(
            binding: HotkeyBinding(keyCode: 18, modifiers: .control),
            activationMode: .pushToTalk
        ),
        "appleTranslate": HotkeyBindingConfig(
            binding: HotkeyBinding(keyCode: 19, modifiers: [.control, .shift]),
            activationMode: .pushToTalk
        ),
        "quickAction": HotkeyBindingConfig(
            binding: HotkeyBinding(keyCode: 21, modifiers: .control),
            activationMode: .pushToTalk
        ),
        "quickClipboard": HotkeyBindingConfig(
            binding: HotkeyBinding(keyCode: 23, modifiers: .control),
            activationMode: .pushToTalk
        ),
    ]

    // MARK: - Example Actions

    static let exampleActions: [CustomAction] = [
        CustomAction(
            name: "Translate (LLM)",
            hotkey: HotkeyBinding(keyCode: 19, modifiers: .control),
            activationMode: .pushToTalk,
            promptTemplate: defaultTranslatePrompt
        ),
        CustomAction(
            name: "Smart Fix",
            hotkey: HotkeyBinding(keyCode: 20, modifiers: .control),
            activationMode: .pushToTalk,
            promptTemplate: defaultSmartFixPrompt
        ),
        CustomAction(
            name: "Summarize Clipboard",
            hotkey: HotkeyBinding(keyCode: 0, modifiers: KeyModifiers(rawValue: 0)),
            activationMode: .pushToTalk,
            promptTemplate: "Summarize the following text concisely:\n\n{{clipboard}}"
        ),
        CustomAction(
            name: "Ask About Clipboard",
            hotkey: HotkeyBinding(keyCode: 0, modifiers: KeyModifiers(rawValue: 0)),
            activationMode: .pushToTalk,
            promptTemplate: "{{userPrompt}}\n\nContext:\n{{clipboard}}"
        ),
    ]
}

@MainActor
@Observable
final class SettingsService {
    var hotkeyBindings: [String: EchoActConfig.HotkeyBindingConfig]
    var providers: [LLMProviderConfig]
    var customActions: [CustomAction]
    var defaultProviderName: String?
    var transcriptionProviderName: String?
    var transcriptionModel: String
    var transcriptionAPIFormat: TranscriptionAPIFormat
    var transcriptionPrompt: String
    var transcriptionEngine: TranscriptionEngine
    var assemblyAISpeechModel: String
    var assemblyAILanguageDetection: Bool
    var inputDeviceID: String?
    var micSensitivity: Float
    var translationSourceLanguage: String
    var translationTargetLanguage: String
    var dictationExcludeFromHistory: Bool

    var autoLaunch: Bool {
        didSet { UserDefaults.standard.set(autoLaunch, forKey: "autoLaunch") }
    }
    var autoInsert: Bool {
        didSet { UserDefaults.standard.set(autoInsert, forKey: "autoInsert") }
    }
    /// After auto-inserting, put the user's previous clipboard back (see `ClipboardSnapshot`).
    var preserveClipboard: Bool {
        didSet { UserDefaults.standard.set(preserveClipboard, forKey: "preserveClipboard") }
    }
    var defaultMode: String {
        didSet { UserDefaults.standard.set(defaultMode, forKey: "defaultMode") }
    }
    var widgetVisible: Bool {
        didSet { UserDefaults.standard.set(widgetVisible, forKey: "widgetVisible") }
    }
    var widgetCollapseDelay: TimeInterval {
        didSet { UserDefaults.standard.set(widgetCollapseDelay, forKey: "widgetCollapseDelay") }
    }
    /// Custom widget status icons: an emoji, or an SF Symbol name. Empty = the default microphone icons.
    var widgetIdleIcon: String {
        didSet { UserDefaults.standard.set(widgetIdleIcon, forKey: "widgetIdleIcon") }
    }
    var widgetRecordingIcon: String {
        didSet { UserDefaults.standard.set(widgetRecordingIcon, forKey: "widgetRecordingIcon") }
    }
    /// Slide the idle widget to the nearest screen edge, leaving a small tab visible.
    var widgetAutoHide: Bool {
        didSet { UserDefaults.standard.set(widgetAutoHide, forKey: "widgetAutoHide") }
    }

    /// Voice used by "Read aloud"; empty = the best installed English voice.
    var readAloudVoiceID: String {
        didSet { UserDefaults.standard.set(readAloudVoiceID, forKey: "readAloudVoiceID") }
    }
    /// Local network transcription server (see `LocalTranscriptionServer`). Off by default.
    var localServerEnabled: Bool {
        didSet { UserDefaults.standard.set(localServerEnabled, forKey: "localServerEnabled") }
    }
    var localServerPort: Int {
        didSet { UserDefaults.standard.set(localServerPort, forKey: "localServerPort") }
    }
    var localServerToken: String {
        didSet { UserDefaults.standard.set(localServerToken, forKey: "localServerToken") }
    }

    private let configURL: URL

    /// Resolve the provider config for a given provider name, falling back to default then first available.
    func resolveProvider(name: String?) -> LLMProviderConfig? {
        if let name, let config = providers.first(where: { $0.name == name }) {
            return config
        }
        if let defaultName = defaultProviderName, let config = providers.first(where: { $0.name == defaultName }) {
            return config
        }
        return providers.first
    }

    /// The effective provider name for a given action override — returns the actual name that will be used.
    func effectiveProviderName(override: String?) -> String? {
        resolveProvider(name: override)?.name
    }

    init(configURL: URL = Constants.configFileURL) {
        self.configURL = configURL
        var config = Self.loadConfig(from: configURL)

        // Migrate predefined actions into custom actions (one-time)
        if !config.actionsSeeded {
            config = Self.migratePredefinedActions(config)
        }

        // Merge in any new built-in hotkeys that aren't in the saved config
        var bindings = config.hotkeyBindings
        for (key, value) in EchoActConfig.defaultHotkeys where bindings[key] == nil {
            bindings[key] = value
        }
        // Remove legacy built-in hotkey entries that are now custom actions
        bindings.removeValue(forKey: "translate")
        bindings.removeValue(forKey: "smartFix")
        self.hotkeyBindings = bindings

        self.providers = config.providers
        self.customActions = config.customActions
        self.defaultProviderName = config.defaultProviderName
        self.transcriptionProviderName = config.transcriptionProviderName
        self.transcriptionModel = config.transcriptionModel
        self.transcriptionAPIFormat = TranscriptionAPIFormat(rawValue: config.transcriptionAPIFormat) ?? .whisper
        self.transcriptionPrompt = config.transcriptionPrompt
        self.transcriptionEngine = config.transcriptionEngine.flatMap { TranscriptionEngine(rawValue: $0) } ?? .fluidAudio
        self.assemblyAISpeechModel = config.assemblyAISpeechModel ?? "universal-3-pro"
        self.assemblyAILanguageDetection = config.assemblyAILanguageDetection ?? true
        self.inputDeviceID = config.inputDeviceID
        self.micSensitivity = config.micSensitivity ?? 20
        self.translationSourceLanguage = config.translationSourceLanguage
        self.translationTargetLanguage = config.translationTargetLanguage
        self.dictationExcludeFromHistory = config.dictationExcludeFromHistory

        let defaults = UserDefaults.standard
        self.autoLaunch = defaults.bool(forKey: "autoLaunch")
        self.autoInsert = defaults.object(forKey: "autoInsert") == nil ? true : defaults.bool(forKey: "autoInsert")
        self.preserveClipboard = defaults.bool(forKey: "preserveClipboard")
        self.defaultMode = defaults.string(forKey: "defaultMode") ?? TranscriptionMode.dictation.rawValue
        self.widgetVisible = defaults.object(forKey: "widgetVisible") == nil ? true : defaults.bool(forKey: "widgetVisible")
        self.widgetCollapseDelay = defaults.object(forKey: "widgetCollapseDelay") == nil ? 3.0 : defaults.double(forKey: "widgetCollapseDelay")
        self.widgetIdleIcon = defaults.string(forKey: "widgetIdleIcon") ?? ""
        self.widgetRecordingIcon = defaults.string(forKey: "widgetRecordingIcon") ?? ""
        self.readAloudVoiceID = defaults.string(forKey: "readAloudVoiceID") ?? ""
        self.localServerEnabled = defaults.bool(forKey: "localServerEnabled")
        self.localServerPort = defaults.object(forKey: "localServerPort") == nil ? 47653 : defaults.integer(forKey: "localServerPort")
        self.localServerToken = defaults.string(forKey: "localServerToken") ?? ""
        self.widgetAutoHide = defaults.object(forKey: "widgetAutoHide") == nil ? true : defaults.bool(forKey: "widgetAutoHide")
    }

    /// Migrate old predefined translate/smartFix settings into custom actions
    private static func migratePredefinedActions(_ config: EchoActConfig) -> EchoActConfig {
        var config = config
        var actions = config.customActions

        // If user had existing predefined settings, migrate them with their customizations
        let hasLegacyTranslate = config.translatePrompt != nil
        let hasLegacySmartFix = config.smartFixPrompt != nil

        if hasLegacyTranslate || hasLegacySmartFix {
            // Migrate Translate
            let translateHotkey = config.hotkeyBindings["translate"]
            let translateAction = CustomAction(
                name: "Translate (LLM)",
                hotkey: translateHotkey?.binding ?? HotkeyBinding(keyCode: 19, modifiers: .control),
                activationMode: translateHotkey?.activationMode ?? .pushToTalk,
                promptTemplate: config.translatePrompt ?? EchoActConfig.defaultTranslatePrompt,
                providerOverride: config.translateProviderName,
                excludeFromHistory: config.translateExcludeFromHistory ?? false
            )
            actions.insert(translateAction, at: 0)

            // Migrate Smart Fix
            let smartFixHotkey = config.hotkeyBindings["smartFix"]
            let smartFixAction = CustomAction(
                name: "Smart Fix",
                hotkey: smartFixHotkey?.binding ?? HotkeyBinding(keyCode: 20, modifiers: .control),
                activationMode: smartFixHotkey?.activationMode ?? .pushToTalk,
                promptTemplate: config.smartFixPrompt ?? EchoActConfig.defaultSmartFixPrompt,
                providerOverride: config.smartFixProviderName,
                excludeFromHistory: config.smartFixExcludeFromHistory ?? false
            )
            actions.insert(smartFixAction, at: 1)
        } else {
            // Fresh install — seed with the first two example actions (Translate + Smart Fix)
            let examples = EchoActConfig.exampleActions
            actions.insert(contentsOf: examples.prefix(2), at: 0)
        }

        config.customActions = actions
        config.actionsSeeded = true
        return config
    }

    /// Returns example actions that are not already present (by name) in the user's actions
    func missingExampleActions() -> [CustomAction] {
        let existingNames = Set(customActions.map { $0.name })
        return EchoActConfig.exampleActions.filter { !existingNames.contains($0.name) }
    }

    func addExampleActions(_ examples: [CustomAction]) {
        customActions.append(contentsOf: examples)
        save()
        NotificationCenter.default.post(name: NSNotification.Name("HotkeysChanged"), object: nil)
    }

    func save() {
        let config = EchoActConfig(
            hotkeyBindings: hotkeyBindings,
            providers: providers,
            customActions: customActions,
            defaultProviderName: defaultProviderName,
            transcriptionProviderName: transcriptionProviderName,
            transcriptionModel: transcriptionModel,
            transcriptionAPIFormat: transcriptionAPIFormat.rawValue,
            transcriptionPrompt: transcriptionPrompt,
            transcriptionEngine: transcriptionEngine.rawValue,
            assemblyAISpeechModel: assemblyAISpeechModel,
            assemblyAILanguageDetection: assemblyAILanguageDetection,
            inputDeviceID: inputDeviceID,
            micSensitivity: micSensitivity,
            translationSourceLanguage: translationSourceLanguage,
            translationTargetLanguage: translationTargetLanguage,
            dictationExcludeFromHistory: dictationExcludeFromHistory,
            actionsSeeded: true
        )
        if let data = try? JSONEncoder().encode(config) {
            try? data.write(to: configURL, options: .atomic)
        }
    }

    private static func loadConfig(from url: URL) -> EchoActConfig {
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(EchoActConfig.self, from: data)
        else {
            return EchoActConfig()
        }
        return config
    }
}
