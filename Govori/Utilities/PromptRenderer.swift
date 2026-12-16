import Foundation

enum PromptRenderer {
    static func render(
        template: String,
        transcription: String = "",
        language: String = "",
        clipboard: String = "",
        targetLanguage: String = ""
    ) -> String {
        template
            .replacingOccurrences(of: "{{transcription}}", with: transcription)
            .replacingOccurrences(of: "{{userPrompt}}", with: transcription)
            .replacingOccurrences(of: "{{language}}", with: language)
            .replacingOccurrences(of: "{{clipboard}}", with: clipboard)
            .replacingOccurrences(of: "{{targetLanguage}}", with: targetLanguage)
    }
}
