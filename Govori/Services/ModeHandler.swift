import Foundation

@MainActor
protocol ModeHandler {
    func handle(text: String, context: ModeContext) async
}

/// All dependencies a mode handler needs to act on transcribed text.
/// Pass `history: nil` to skip saving (e.g. when reprocessing from history).
@MainActor
struct ModeContext {
    let transcription: TranscriptionService
    let textInsertion: TextInsertionService
    let history: HistoryService?
    let llm: LLMService
    let settings: SettingsService
    var quickActionController: QuickActionPanelController?
    let translate: (String, String?, String) async -> String?
    let duration: TimeInterval
}

@MainActor
struct DictationHandler: ModeHandler {
    func handle(text: String, context: ModeContext) async {
        context.transcription.lastTranscription = text
        context.transcription.lastProcessedText = nil
        context.transcription.state = .ready
        context.textInsertion.insert(text: text, autoInsert: context.settings.autoInsert, preserveClipboard: context.settings.preserveClipboard)
        if !context.settings.dictationExcludeFromHistory {
            context.history?.save(
                text: text,
                processedText: nil,
                mode: .dictation,
                actionDisplayName: "Dictation",
                language: context.transcription.detectedLanguage,
                duration: context.duration
            )
        }
    }
}

@MainActor
struct QuickActionHandler: ModeHandler {
    func handle(text: String, context: ModeContext) async {
        context.transcription.lastTranscription = text
        context.transcription.state = .ready
        context.quickActionController?.show(text: text)
    }
}

@MainActor
struct AppleTranslateHandler: ModeHandler {
    func handle(text: String, context: ModeContext) async {
        print("🌐 Using Apple Translation...")
        let translated = await context.translate(
            text,
            context.settings.translationSourceLanguage,
            context.settings.translationTargetLanguage
        )
        let finalText = translated ?? text
        context.transcription.lastTranscription = text
        context.transcription.lastProcessedText = translated
        context.transcription.state = .ready
        context.textInsertion.insert(text: finalText, autoInsert: context.settings.autoInsert, preserveClipboard: context.settings.preserveClipboard)
        context.history?.save(
            text: text,
            processedText: translated,
            mode: .translate,
            actionDisplayName: "Apple Translate",
            language: context.transcription.detectedLanguage,
            duration: context.duration
        )
    }
}

@MainActor
struct CustomActionHandler: ModeHandler {
    let action: CustomAction

    func handle(text: String, context: ModeContext) async {
        print("🔄 Processing with action: \(action.name)")
        let processedText = try? await context.llm.process(
            text: text,
            action: action,
            settings: context.settings
        )
        print("LLM result: \(processedText?.prefix(50) ?? "nil")")

        let finalText = processedText ?? text
        context.transcription.lastTranscription = text
        context.transcription.lastProcessedText = processedText
        context.transcription.state = .ready
        context.textInsertion.insert(text: finalText, autoInsert: context.settings.autoInsert, preserveClipboard: context.settings.preserveClipboard)

        if !action.excludeFromHistory {
            context.history?.save(
                text: text,
                processedText: processedText,
                mode: .custom,
                customActionName: action.name,
                actionDisplayName: action.name,
                language: context.transcription.detectedLanguage,
                duration: context.duration
            )
        }
    }
}
