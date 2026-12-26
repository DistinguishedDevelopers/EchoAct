import SwiftUI
import AVFoundation
import ServiceManagement
#if canImport(Translation)
@preconcurrency import Translation
#endif

struct GeneralSettingsView: View {
    @Bindable var settings: SettingsService

    @State private var langPairStatus: LangPairStatus = .unknown
    @State private var needsDownloadDetail: String?
    @State private var sourceInstalled: Bool = true
    @State private var targetInstalled: Bool = true
    @State private var downloadTrigger: Int = 0
    @State private var downloadSourceLang: String = "auto"
    @State private var downloadTargetLang: String = "en"
    @State private var downloadError: String?

    // MARK: - Read aloud

    @State private var englishVoices: [AVSpeechSynthesisVoice] = []

    private var readAloudSection: some View {
        Section("Read Aloud") {
            Picker("Voice", selection: $settings.readAloudVoiceID) {
                Text("Automatic (best English voice)").tag("")
                ForEach(englishVoices, id: \.identifier) { voice in
                    Text("\(voice.name) · \(SpeechReader.qualityName(voice.quality)) · \(voice.language)").tag(voice.identifier)
                }
            }
            HStack {
                Button("Preview") {
                    SpeechReader.shared.speak("Hello! This is how I sound when reading your text aloud.",
                                              voiceID: settings.readAloudVoiceID)
                }
                Button("Slowly") {
                    SpeechReader.shared.speak("Hello! This is how I sound when reading your text aloud.",
                                              slow: true, voiceID: settings.readAloudVoiceID)
                }
            }
            if !SpeechReader.hasHighQualityEnglishVoice || englishVoices.allSatisfy({ $0.quality == .default }) {
                Text("Only the basic voices are installed. Enhanced and Premium voices sound much more natural. macOS cannot download them from inside an app: open System Settings → Accessibility → Spoken Content → System voice, choose Manage Voices… and download an English voice marked Enhanced or Premium. It will show up here automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open Accessibility Settings…") { SpeechReader.openVoiceSettings() }
            } else {
                Text("Pick \"Read aloud\" in the quick action menu (Quick Clipboard hotkey) to hear copied text.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { englishVoices = SpeechReader.englishVoices() }
        .onReceive(NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)) { _ in
            englishVoices = SpeechReader.englishVoices()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            englishVoices = SpeechReader.englishVoices()
        }
    }

    private func iconField(_ title: String, text: Binding<String>, presets: [String]) -> some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                TextField(title, text: text, prompt: Text("Default").foregroundStyle(.secondary))
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(width: 140)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.primary.opacity(0.08))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.2)))
                    )
                    .contentShape(Rectangle())
                Menu {
                    ForEach(presets, id: \.self) { preset in
                        Button(preset) { text.wrappedValue = preset }
                    }
                    Divider()
                    Button("More emoji…") { NSApp.orderFrontCharacterPalette(nil) }
                    Button("Default") { text.wrappedValue = "" }
                } label: {
                    Image(systemName: "face.smiling")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
    }

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch at login", isOn: $settings.autoLaunch)
                    .onChange(of: settings.autoLaunch) { _, newValue in
                        if newValue {
                            try? SMAppService.mainApp.register()
                        } else {
                            try? SMAppService.mainApp.unregister()
                        }
                    }
            }
            Section("Text Insertion") {
                Toggle("Auto-insert at cursor", isOn: $settings.autoInsert)
                Text("When disabled, text is only copied to clipboard.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Restore my clipboard after pasting", isOn: $settings.preserveClipboard)
                    .disabled(!settings.autoInsert)
                Text("Puts back whatever you had copied before dictation. Skipped if you copy something new in the meantime.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
Section("History") {
                Toggle("Exclude dictation from history", isOn: $settings.dictationExcludeFromHistory)
            }

            translationSection

            readAloudSection

            Section("Widget") {
                Toggle("Show floating widget", isOn: $settings.widgetVisible)
                iconField("Idle icon", text: $settings.widgetIdleIcon, presets: ["⚪️", "⚫️", "🔘", "🎙️", "💤", "👂"])
                iconField("Recording icon", text: $settings.widgetRecordingIcon, presets: ["🔴", "🟢", "⏺️", "🎤", "🔊", "✨"])
                Text("Click a field and type an emoji (Ctrl+Cmd+Space opens the emoji picker) or an SF Symbol name such as waveform. Leave empty for the default microphone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Hide to screen edge when idle", isOn: $settings.widgetAutoHide)
                Text("The widget slides to the nearest side of the screen, leaving a small tab. Move the mouse onto the tab to bring it back.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Auto-collapse after", selection: $settings.widgetCollapseDelay) {
                    Text("2 seconds").tag(2.0)
                    Text("3 seconds").tag(3.0)
                    Text("5 seconds").tag(5.0)
                    Text("10 seconds").tag(10.0)
                    Text("Never").tag(0.0)
                }
            }
        }
        .formStyle(.grouped)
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
    }

    // MARK: - Translation Section

    private var langCheckID: String {
        "\(settings.translationSourceLanguage)-\(settings.translationTargetLanguage)"
    }

    @ViewBuilder
    private var translationSection: some View {
        Section("Apple Translate") {
            Text("Used by the built-in Apple Translate hotkey and the Quick Action popup.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Picker("From", selection: $settings.translationSourceLanguage) {
                Text("Auto-detect").tag("auto")
                ForEach(TranslationLanguage.supported) { lang in
                    Text(lang.displayName).tag(lang.code)
                }
            }
            .onChange(of: settings.translationSourceLanguage) { _, _ in
                settings.save()
            }

            Picker("To", selection: $settings.translationTargetLanguage) {
                ForEach(TranslationLanguage.supported) { lang in
                    Text(lang.displayName).tag(lang.code)
                }
            }
            .onChange(of: settings.translationTargetLanguage) { _, _ in
                settings.save()
            }

            appleTranslationStatus
        }
        .task(id: langCheckID) {
            await checkLanguageAvailability()
        }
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
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .installed:
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption)
                Text("\(sourceName) -> \(targetName) is ready.")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        case .needsDownload:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                    Text(needsDownloadDetail ?? "\(sourceName) -> \(targetName) needs to be downloaded.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                HStack(spacing: 12) {
                    Button("Download Languages") {
                        triggerDownload()
                    }
                    .font(.caption)
                    Button("Open System Settings") {
                        openTranslationSettings()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                if let downloadError {
                    Text(downloadError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        case .unsupported:
            HStack(spacing: 4) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
                Text("\(sourceName) -> \(targetName) is not supported by Apple Translation.")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        case .unavailable:
            HStack(spacing: 4) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                Text("Apple Translation requires macOS 15 or later.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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

                // Figure out which languages specifically need downloading
                if settings.translationSourceLanguage != "auto" {
                    let source = Locale.Language(identifier: settings.translationSourceLanguage)
                    let sourceName = TranslationLanguage.name(for: settings.translationSourceLanguage)
                    let english = Locale.Language(identifier: "en")

                    // Check source language against English
                    let srcStatus = await availability.status(from: source, to: english)
                    sourceInstalled = srcStatus == .installed

                    // Check English against target language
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
                    // With auto-detect we can't check source individually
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
            // Can't isolate individual languages, or both need downloading — download the pair
            downloadSourceLang = srcLang
            downloadTargetLang = tgtLang
        } else if !sourceInstalled {
            // Only source needs downloading — pair it with English (which is installed)
            downloadSourceLang = srcLang
            downloadTargetLang = "en"
        } else if !targetInstalled {
            // Only target needs downloading — pair it with English (which is installed)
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
}

// MARK: - Translation Download Modifier

/// Wraps `.translationTask` behind an availability check so the rest of the view compiles on macOS 14.
/// When `trigger` changes, it creates a new TranslationSession.Configuration and calls prepareTranslation().
struct TranslationDownloadModifier: ViewModifier {
    let trigger: Int
    let sourceLang: String
    let targetLang: String
    let onPrepared: () async -> Void
    let onError: (String) -> Void

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            TranslationDownloadView(
                trigger: trigger,
                sourceLang: sourceLang,
                targetLang: targetLang,
                onPrepared: onPrepared,
                onError: onError
            ) {
                content
            }
        } else {
            content
        }
    }
}

@available(macOS 15, *)
struct TranslationDownloadView<Content: View>: View {
    let trigger: Int
    let sourceLang: String
    let targetLang: String
    let onPrepared: () async -> Void
    let onError: (String) -> Void
    @ViewBuilder let content: Content

    @State private var configuration: TranslationSession.Configuration?

    var body: some View {
        content
            .translationTask(configuration) { session in
                do {
                    try await session.prepareTranslation()
                    await onPrepared()
                } catch {
                    onError(error.localizedDescription)
                }
            }
            .onChange(of: trigger) { _, newValue in
                guard newValue > 0 else { return }
                let source: Locale.Language? = sourceLang == "auto"
                    ? nil
                    : Locale.Language(identifier: sourceLang)
                let target = Locale.Language(identifier: targetLang)

                if configuration != nil {
                    configuration?.invalidate()
                } else {
                    configuration = TranslationSession.Configuration(
                        source: source,
                        target: target
                    )
                }
            }
    }
}

enum LangPairStatus {
    case unknown
    case checking
    case installed
    case needsDownload
    case unsupported
    case unavailable
}
