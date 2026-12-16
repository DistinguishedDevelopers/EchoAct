import Testing
import Foundation
@testable import EchoAct

@Suite("LLMService")
struct LLMServiceTests {
    /// Settings backed by a throwaway config file (never the user's real one) with one provider configured.
    @MainActor
    private func makeSettings(withProvider: Bool = true) -> SettingsService {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let settings = SettingsService(configURL: dir.appendingPathComponent("config.json"))
        settings.providers = withProvider
            ? [LLMProviderConfig(name: "Test", baseURL: "http://localhost", apiKey: "key", model: "m")]
            : []
        settings.translationTargetLanguage = "English"
        return settings
    }

    private func translateAction() -> CustomAction {
        CustomAction(
            name: "Translate",
            hotkey: HotkeyBinding(keyCode: 0, modifiers: KeyModifiers(rawValue: 0)),
            activationMode: .pushToTalk,
            promptTemplate: EchoActConfig.defaultTranslatePrompt
        )
    }

    @Test("Translation action produces correct result")
    func translationPrompt() async throws {
        let mock = MockLLMProvider()
        mock.responseToReturn = "Hello world"
        let service = await LLMService()
        await service.setProvider(mock)
        let settings = await makeSettings()

        let result = try await service.process(text: "Привет мир", action: translateAction(), settings: settings)

        #expect(result == "Hello world")
        // The provider received the rendered prompt: target language and the dictated text filled in.
        let message = try #require(mock.receivedMessages.first)
        #expect(message.contains("English"))
        #expect(message.contains("Привет мир"))
        #expect(!message.contains("{{"))
    }

    @Test("Provider failure falls back to raw text")
    func providerFailureFallback() async throws {
        let mock = MockLLMProvider()
        mock.shouldFail = true
        let service = await LLMService()
        await service.setProvider(mock)
        let settings = await makeSettings()

        let result = try await service.process(text: "original", action: translateAction(), settings: settings)

        #expect(result == "original")  // Fallback
        #expect(mock.receivedMessages.count == 1)  // The mock really was called and failed
    }

    @Test("No provider configured returns the original text and reports an error")
    func noProviderConfigured() async throws {
        let mock = MockLLMProvider()
        let service = await LLMService()
        await service.setProvider(mock)
        let settings = await makeSettings(withProvider: false)

        let result = try await service.process(text: "original", action: translateAction(), settings: settings)

        #expect(result == "original")
        #expect(mock.receivedMessages.isEmpty)
        #expect(await service.lastError != nil)
    }
}
