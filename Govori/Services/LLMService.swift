import Foundation
import AppKit

@MainActor
@Observable
final class LLMService {
    var lastError: String?
    var isProcessing = false
    var activeActionName: String?
    private var provider: (any LLMProvider)?

    func setProvider(_ provider: any LLMProvider) {
        self.provider = provider
    }

    func configureProvider(from config: LLMProviderConfig) {
        self.provider = OpenAICompatibleProvider(config: config)
    }

    func process(
        text: String,
        action: CustomAction,
        settings: SettingsService
    ) async throws -> String {
        guard let providerConfig = settings.resolveProvider(name: action.providerOverride) else {
            print("❌ No LLM provider configured, returning original text")
            lastError = "No LLM provider configured. Add one in Settings → Providers."
            return text
        }

        let resolvedProvider = OpenAICompatibleProvider(config: providerConfig)
        print("🔌 Using provider: \(providerConfig.name)")

        let clipboard = action.usesClipboard
            ? (NSPasteboard.general.string(forType: .string) ?? "")
            : ""
        let rendered = renderTemplate(action.promptTemplate, transcription: text, language: nil, targetLanguage: settings.translationTargetLanguage, clipboard: clipboard)
        print("📝 Rendered prompt: \(rendered.prefix(200))")

        activeActionName = action.name
        isProcessing = true
        defer {
            isProcessing = false
            activeActionName = nil
        }

        let timeout = providerConfig.timeout
        print("⏱️ Timeout: \(timeout)s")

        return await processWithFallback(provider: resolvedProvider, systemPrompt: "You are a helpful assistant.", userMessage: rendered, fallback: text, timeout: timeout)
    }

    func testAction(
        prompt: String,
        testText: String,
        providerConfig: LLMProviderConfig,
        targetLanguage: String
    ) async throws -> String {
        let provider = OpenAICompatibleProvider(config: providerConfig)
        let clipboard = NSPasteboard.general.string(forType: .string) ?? ""
        let rendered = renderTemplate(prompt, transcription: testText, language: "auto-detect", targetLanguage: targetLanguage, clipboard: clipboard)
        return try await provider.process(systemPrompt: "You are a helpful assistant.", userMessage: rendered)
    }

    private func renderTemplate(_ template: String, transcription: String, language: String?, targetLanguage: String, clipboard: String = "") -> String {
        template
            .replacingOccurrences(of: "{{transcription}}", with: transcription)
            .replacingOccurrences(of: "{{userPrompt}}", with: transcription)
            .replacingOccurrences(of: "{{language}}", with: language ?? "unknown")
            .replacingOccurrences(of: "{{targetLanguage}}", with: targetLanguage)
            .replacingOccurrences(of: "{{clipboard}}", with: clipboard)
    }

    private func processWithFallback(provider: any LLMProvider, systemPrompt: String, userMessage: String, fallback: String, timeout: TimeInterval) async -> String {
        do {
            return try await withThrowingTaskGroup(of: String.self) { group in
                group.addTask {
                    try await provider.process(systemPrompt: systemPrompt, userMessage: userMessage)
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(timeout))
                    throw LLMError.timeout
                }
                guard let result = try await group.next() else { return fallback }
                group.cancelAll()
                return result
            }
        } catch {
            print("❌ LLM call failed: \(error.localizedDescription)")
            lastError = error.localizedDescription
            return fallback
        }
    }
}
