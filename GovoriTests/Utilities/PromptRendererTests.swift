import Testing
import Foundation
@testable import EchoAct

@Suite("PromptRenderer")
struct PromptRendererTests {
    @Test("Replaces every placeholder")
    func replacesAllPlaceholders() {
        let result = PromptRenderer.render(
            template: "{{transcription}}|{{userPrompt}}|{{language}}|{{clipboard}}|{{targetLanguage}}",
            transcription: "hello",
            language: "English",
            clipboard: "clip",
            targetLanguage: "French"
        )
        #expect(result == "hello|hello|English|clip|French")
    }

    @Test("Replaces repeated placeholders")
    func replacesRepeatedPlaceholders() {
        let result = PromptRenderer.render(template: "{{transcription}} and {{transcription}}", transcription: "x")
        #expect(result == "x and x")
    }

    @Test("Omitted values become empty strings")
    func omittedValuesAreEmpty() {
        let result = PromptRenderer.render(template: "[{{language}}][{{clipboard}}][{{targetLanguage}}]")
        #expect(result == "[][][]")
    }

    @Test("Template without placeholders is unchanged")
    func templateWithoutPlaceholders() {
        #expect(PromptRenderer.render(template: "Just text", transcription: "ignored") == "Just text")
        #expect(PromptRenderer.render(template: "") == "")
    }

    @Test("Unknown placeholders are left alone")
    func unknownPlaceholdersUntouched() {
        #expect(PromptRenderer.render(template: "{{unknown}} {{transcription}}", transcription: "a") == "{{unknown}} a")
    }

    @Test("CustomAction renders through PromptRenderer")
    func customActionUsesRenderer() {
        let action = CustomAction(
            name: "Fix",
            hotkey: HotkeyBinding(keyCode: 18, modifiers: [.control]),
            activationMode: .pushToTalk,
            promptTemplate: "{{userPrompt}} / {{clipboard}} / {{targetLanguage}}"
        )
        let result = action.renderedPrompt(transcription: "t", language: "en", clipboard: "c", targetLanguage: "de")
        #expect(result == "t / c / de")
    }
}
