import Foundation

struct TranslationLanguage: Identifiable, Hashable {
    let code: String
    let name: String

    var id: String { code }

    /// Display string for pickers: "English (en)"
    var displayName: String {
        "\(name) (\(code))"
    }

    /// Languages supported by Apple Translation.
    /// Users need to download these in System Settings > General > Language & Region > Translation Languages.
    static let supported: [TranslationLanguage] = [
        TranslationLanguage(code: "ar", name: "Arabic"),
        TranslationLanguage(code: "zh-Hans", name: "Chinese (Simplified)"),
        TranslationLanguage(code: "zh-Hant", name: "Chinese (Traditional)"),
        TranslationLanguage(code: "cs", name: "Czech"),
        TranslationLanguage(code: "da", name: "Danish"),
        TranslationLanguage(code: "nl", name: "Dutch"),
        TranslationLanguage(code: "en", name: "English"),
        TranslationLanguage(code: "fi", name: "Finnish"),
        TranslationLanguage(code: "fr", name: "French"),
        TranslationLanguage(code: "de", name: "German"),
        TranslationLanguage(code: "el", name: "Greek"),
        TranslationLanguage(code: "he", name: "Hebrew"),
        TranslationLanguage(code: "hi", name: "Hindi"),
        TranslationLanguage(code: "hu", name: "Hungarian"),
        TranslationLanguage(code: "id", name: "Indonesian"),
        TranslationLanguage(code: "it", name: "Italian"),
        TranslationLanguage(code: "ja", name: "Japanese"),
        TranslationLanguage(code: "ko", name: "Korean"),
        TranslationLanguage(code: "ms", name: "Malay"),
        TranslationLanguage(code: "nb", name: "Norwegian"),
        TranslationLanguage(code: "pl", name: "Polish"),
        TranslationLanguage(code: "pt", name: "Portuguese"),
        TranslationLanguage(code: "ro", name: "Romanian"),
        TranslationLanguage(code: "ru", name: "Russian"),
        TranslationLanguage(code: "sk", name: "Slovak"),
        TranslationLanguage(code: "es", name: "Spanish"),
        TranslationLanguage(code: "sv", name: "Swedish"),
        TranslationLanguage(code: "th", name: "Thai"),
        TranslationLanguage(code: "tr", name: "Turkish"),
        TranslationLanguage(code: "uk", name: "Ukrainian"),
        TranslationLanguage(code: "vi", name: "Vietnamese"),
    ]

    /// Look up the display name for a language code.
    static func name(for code: String) -> String {
        supported.first(where: { $0.code == code })?.name ?? code
    }
}
