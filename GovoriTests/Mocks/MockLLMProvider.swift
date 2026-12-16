import Foundation
@testable import EchoAct

final class MockLLMProvider: LLMProvider, @unchecked Sendable {
    var responseToReturn = "processed text"
    var shouldFail = false
    /// The user messages (rendered prompts) received so far.
    private(set) var receivedMessages: [String] = []

    func process(systemPrompt: String, userMessage: String) async throws -> String {
        receivedMessages.append(userMessage)
        if shouldFail { throw LLMError.requestFailed("Mock failure") }
        return responseToReturn
    }

    func testConnection() async throws -> Bool { !shouldFail }
}
