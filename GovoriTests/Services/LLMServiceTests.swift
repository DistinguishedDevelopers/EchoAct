import Testing
import Foundation
@testable import EchoAct

@Suite("LLMService")
struct LLMServiceTests {
    @Test("Translation action produces correct result")
    func translationPrompt() async throws {
        let mock = MockLLMProvider()
        mock.responseToReturn = "Hello world"
        let service = await LLMService()
        await service.setProvider(mock)
        let settings = await SettingsService()

        let action = CustomAction(
            name: "Translate",
            hotkey: HotkeyBinding(keyCode: 0, modifiers: KeyModifiers(rawValue: 0)),
            activationMode: .pushToTalk,
            promptTemplate: EchoActConfig.defaultTranslatePrompt,
        )

        let result = try await service.process(
            text: "Привет мир",
            action: action,
            settings: settings
        )
        #expect(result == "Hello world")
    }

    @Test("Timeout falls back to raw text")
    func timeoutFallback() async throws {
        let mock = MockLLMProvider()
        mock.shouldFail = true
        let service = await LLMService()
        await service.setProvider(mock)
        let settings = await SettingsService()

        let action = CustomAction(
            name: "Translate",
            hotkey: HotkeyBinding(keyCode: 0, modifiers: KeyModifiers(rawValue: 0)),
            activationMode: .pushToTalk,
            promptTemplate: EchoActConfig.defaultTranslatePrompt,
        )

        let result = try await service.process(
            text: "original",
            action: action,
            settings: settings
        )
        #expect(result == "original")  // Fallback
    }
}
