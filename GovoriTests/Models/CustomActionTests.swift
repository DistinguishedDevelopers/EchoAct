import Testing
import Foundation
@testable import EchoAct

@Suite("CustomAction")
struct CustomActionTests {
    @Test("Prompt template replaces placeholders")
    func promptTemplateSubstitution() {
        let action = CustomAction(
            name: "Formal",
            hotkey: HotkeyBinding(keyCode: 18, modifiers: [.control]),
            activationMode: .pushToTalk,
            promptTemplate: "Make formal ({{language}}): {{transcription}}"
        )
        let result = action.renderedPrompt(transcription: "hello world", language: "English")
        #expect(result == "Make formal (English): hello world")
    }

    @Test("JSON round-trip encoding")
    func jsonRoundTrip() throws {
        let action = CustomAction(
            name: "Test",
            hotkey: HotkeyBinding(keyCode: 18, modifiers: [.control]),
            activationMode: ActivationMode.toggle,
            promptTemplate: "{{transcription}}"
        )
        let data = try JSONEncoder().encode(action)
        let decoded = try JSONDecoder().decode(CustomAction.self, from: data)
        #expect(decoded.name == action.name)
        #expect(decoded.activationMode == ActivationMode.toggle)
    }
}
