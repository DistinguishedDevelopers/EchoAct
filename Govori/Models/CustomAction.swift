import Foundation

struct CustomAction: Codable, Sendable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var hotkey: HotkeyBinding
    var activationMode: ActivationMode
    var promptTemplate: String
    var providerOverride: String?
    var excludeFromHistory: Bool = false

    /// Whether this action requires voice recording.
    /// Actions with only {{clipboard}} (no {{transcription}} or {{userPrompt}}) skip recording entirely.
    var needsRecording: Bool {
        promptTemplate.contains("{{transcription}}") || promptTemplate.contains("{{userPrompt}}")
    }

    /// Whether this action uses clipboard content.
    var usesClipboard: Bool {
        promptTemplate.contains("{{clipboard}}")
    }

    func renderedPrompt(transcription: String, language: String, clipboard: String = "", targetLanguage: String = "") -> String {
        promptTemplate
            .replacingOccurrences(of: "{{transcription}}", with: transcription)
            .replacingOccurrences(of: "{{userPrompt}}", with: transcription)
            .replacingOccurrences(of: "{{language}}", with: language)
            .replacingOccurrences(of: "{{clipboard}}", with: clipboard)
            .replacingOccurrences(of: "{{targetLanguage}}", with: targetLanguage)
    }
}
