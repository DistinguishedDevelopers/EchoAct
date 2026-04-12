import Foundation
import NaturalLanguage

#if canImport(Translation)
import Translation
#endif

@available(macOS 26, *)
final class AppleTranslationService: Sendable {

    /// Translate text using Apple's on-device Translation framework.
    /// - Parameters:
    ///   - text: The text to translate.
    ///   - sourceLanguage: BCP 47 code (e.g. "ru"), or "auto" / nil for auto-detection.
    ///   - targetLanguage: BCP 47 code (e.g. "en").
    func translate(text: String, sourceLanguage: String?, targetLanguage: String) async throws -> String {
        let target = Locale.Language(identifier: targetLanguage)

        // Resolve source language
        let source: Locale.Language
        if let sourceLanguage, sourceLanguage != "auto" {
            source = Locale.Language(identifier: sourceLanguage)

            // Check that source language is installed
            let availability = LanguageAvailability()
            let sourceStatus = await availability.status(from: source, to: target)
            switch sourceStatus {
            case .installed:
                break
            case .supported:
                let sourceName = TranslationLanguage.name(for: sourceLanguage)
                let targetName = TranslationLanguage.name(for: targetLanguage)
                throw AppleTranslationError.languagePairNotInstalled(
                    source: sourceName,
                    target: targetName
                )
            default:
                let sourceName = TranslationLanguage.name(for: sourceLanguage)
                let targetName = TranslationLanguage.name(for: targetLanguage)
                throw AppleTranslationError.unsupportedLanguagePair(
                    source: sourceName,
                    target: targetName
                )
            }
        } else {
            // Auto-detect source language
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(text)
            guard let detectedLang = recognizer.dominantLanguage else {
                throw AppleTranslationError.cannotDetectLanguage
            }
            source = Locale.Language(identifier: detectedLang.rawValue)

            // Verify this detected pair is available
            let availability = LanguageAvailability()
            let status = await availability.status(from: source, to: target)
            switch status {
            case .installed:
                break
            case .supported:
                let detectedName = TranslationLanguage.name(for: detectedLang.rawValue)
                let targetName = TranslationLanguage.name(for: targetLanguage)
                throw AppleTranslationError.languagePairNotInstalled(
                    source: detectedName,
                    target: targetName
                )
            default:
                let detectedName = TranslationLanguage.name(for: detectedLang.rawValue)
                let targetName = TranslationLanguage.name(for: targetLanguage)
                throw AppleTranslationError.unsupportedLanguagePair(
                    source: detectedName,
                    target: targetName
                )
            }
        }

        let session = TranslationSession(installedSource: source, target: target)
        let response = try await session.translate(text)
        return response.targetText
    }
}

enum AppleTranslationError: Error, LocalizedError {
    case languagePairNotInstalled(source: String, target: String)
    case unsupportedLanguagePair(source: String, target: String)
    case cannotDetectLanguage
    case unavailable

    var errorDescription: String? {
        switch self {
        case .languagePairNotInstalled(let source, let target):
            "\(source) -> \(target) not downloaded. Install both languages in System Settings > General > Language & Region > Translation Languages."
        case .unsupportedLanguagePair(let source, let target):
            "\(source) -> \(target) is not supported by Apple Translation."
        case .cannotDetectLanguage:
            "Could not detect the source language. Set it explicitly in Settings > Translation."
        case .unavailable:
            "Apple Translation is not available on this system."
        }
    }
}
